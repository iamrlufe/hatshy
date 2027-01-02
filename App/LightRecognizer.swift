import CTinyASR
import Foundation

/// Язык речи для лёгкой модели: сама она его не определяет. Остальным моделям он не нужен.
nonisolated enum SpeechLanguage: String, CaseIterable, Identifiable {
    case auto, kk, ru, en

    var id: Self { self }
    var title: String {
        switch self {
        case .auto: tr("Авто")
        case .kk: tr("Казахский")
        case .ru: tr("Русский")
        case .en: tr("Английский")
        }
    }

    static var selected: SpeechLanguage {
        get { UserDefaults.standard.string(forKey: "speechLanguage").flatMap(Self.init) ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "speechLanguage") }
    }

    /// Короткую казахскую речь определитель часто принимает за родственный язык, поэтому их вероятности складываем:
    /// на фразах в 1 с казахский узнаётся в 88 % случаев вместо 40 %.
    private var relatives: Set<String> {
        switch self {
        case .auto: []
        case .kk: ["kk", "ky", "tt", "ba", "uz", "tk", "az", "tr", "mn", "tg"]
        case .ru: ["ru", "uk", "be"]
        case .en: ["en"]
        }
    }

    /// `previous` — язык прошлого куска: говорящий чаще продолжает на нём.
    static func likeliest(_ probabilities: [String: Float], previous: SpeechLanguage?) -> SpeechLanguage {
        func score(_ language: SpeechLanguage) -> Float {
            language.relatives.reduce(0) { $0 + (probabilities[$1] ?? 0) } * (language == previous ? 3 : 1)
        }
        return [.kk, .ru, .en].max { score($0) < score($1) }!
    }
}

/// Лёгкая модель (tinyasr): одна на казахский, другая на русский и английский.
nonisolated final class LightRecognizer {
    private let directory: URL
    private let threads: UInt32
    private var language = SpeechLanguage.auto
    private var previous: SpeechLanguage?
    private var kazakh: OpaquePointer?
    private var russian: OpaquePointer?
    private var detector: OpaquePointer?

    init(directory: URL, threads: Int) {
        self.directory = directory
        self.threads = UInt32(threads)
    }

    deinit {
        tinyasr_free(kazakh)
        tinyasr_free(russian)
        tinylid_free(detector)
    }

    /// Начало новой записи. Грузит только то, что нужно выбранному языку.
    func begin(_ language: SpeechLanguage) throws {
        self.language = language
        previous = nil
        if language == .ru || language == .en { tinyasr_free(kazakh); kazakh = nil }
        if language == .kk { tinyasr_free(russian); russian = nil }
        if language != .auto { tinylid_free(detector); detector = nil }
        if language == .auto || language == .kk, kazakh == nil { kazakh = try load("kk-ky.tzf") }
        if language != .kk, russian == nil { russian = try load("en-ru-uk.tzf") }
        if language == .auto, detector == nil {
            let data = try Data(contentsOf: directory.appending(path: "tinylid.bin"))
            detector = data.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, data.count) }
            guard detector != nil else { throw LightError.load("tinylid.bin") }
            tinylid_set_threads(detector, threads)
        }
    }

    /// `isFinal`: кусок больше не изменится, его язык запоминается для следующего.
    func decode(_ samples: [Float], isFinal: Bool) throws -> Phrase {
        guard !samples.isEmpty else { return Phrase() }
        let spoken = language == .auto ? detect(samples) : language
        let phrase = try recognize(samples, spoken)
        if isFinal, !phrase.text.isEmpty { previous = spoken }
        return phrase
    }

    private func load(_ name: String) throws -> OpaquePointer {
        var reason = [CChar](repeating: 0, count: 512)
        guard let model = tinyasr_load_file(directory.appending(path: name).path(percentEncoded: false),
                                            directory.appending(path: "silero_vad.onnx").path(percentEncoded: false),
                                            &reason, reason.count) else { throw LightError.load(name) }
        tinyasr_set_threads(model, threads)
        return model
    }

    private func detect(_ samples: [Float]) -> SpeechLanguage {
        var values = [Float](repeating: 0, count: Int(tinylid_num_languages(detector)))
        guard tinylid_predict_parallel(detector, samples, samples.count, UInt32(AudioReader.sampleRate), 0, &values) == 0 else {
            return previous ?? .ru
        }
        var probabilities: [String: Float] = [:]
        for (i, value) in values.enumerated() {
            if let name = tinylid_language(detector, UInt32(i)) { probabilities[String(cString: name)] = value }
        }
        return .likeliest(probabilities, previous: previous)
    }

    private func recognize(_ samples: [Float], _ language: SpeechLanguage) throws -> Phrase {
        guard let file = tinyasr_file_new(language == .kk ? kazakh : russian, language.rawValue, 0, nil, 0) else { throw LightError.decode }
        defer { tinyasr_file_free(file) }
        tinyasr_file_push(file, samples, samples.count)
        tinyasr_file_finish(file)
        var words: [TimedWord] = []
        while let json = tinyasr_file_next(file) {
            words += try JSONDecoder().decode([TimedWord].self, from: Data(String(cString: json).utf8))
        }
        return Self.phrase(from: words)
    }

    static func phrase(from words: [TimedWord]) -> Phrase {
        // Многоточие убираем и в токенах, иначе Phrase отбрасывает время всего куска.
        let tokens = words.map(\.text)
        let text = clean(tokens.joined(separator: " "))
        var aligned = tokens
        if let i = aligned.lastIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            aligned[i] = clean(aligned[i])
        }
        return Phrase(text: text, tokens: aligned, times: words.map { Float($0.start) })
    }

    /// Если фраза оборвана на паузе, модель ставит многоточие, а речь продолжается в следующем куске.
    static func clean(_ text: String) -> String {
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.hasSuffix("...") ? String(text.dropLast(3)) : text
    }
}

nonisolated enum LightError: LocalizedError {
    case load(String), decode

    var errorDescription: String? {
        switch self {
        case .decode: tr("Не удалось распознать речь.")
        case .load(let name): tr("Файл модели \(name) не открылся. Удали модель в настройках и скачай снова.")
        }
    }
}
