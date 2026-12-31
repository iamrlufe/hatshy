import AVFoundation
import SwiftUI

/// Запись — это обычные файлы с одним именем: звук `.m4a`, текст `.txt` или оба. Видны и в приложении «Файлы».
nonisolated struct Record: Identifiable, Hashable {
    var name: String
    var date: Date
    var audio: URL?
    var text: URL?
    var id: String { name }
    var files: [URL] { [audio, text].compactMap(\.self) }
    /// Имя дано по дате, а не человеком.
    var isAutoNamed: Bool { name.wholeMatch(of: #/\d{4}-\d\d-\d\d \d\d\.\d\d( \d+)?/#) != nil }

    /// Как запись называется в ленте: имя, если его дал человек, иначе начало текста.
    func title(text: String) -> String {
        guard isAutoNamed else { return name }
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return tr("Без текста") }
        var title = ""
        for word in words {
            if !title.isEmpty, title.count + word.count > 30 { return title + "…" }
            title += (title.isEmpty ? "" : " ") + word
            if ".!?".contains(word.last!) { return String(title.dropLast(word.last == "." ? 1 : 0)) }
        }
        return title
    }

    /// Текст под заголовком: то, что уже стоит в заголовке, не повторяем.
    func preview(text: String) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard isAutoNamed else { return String(flat.prefix(200)) }
        let title = title(text: text)
        let shown = title.hasSuffix("…") ? String(title.dropLast()) : title
        guard flat.hasPrefix(shown) else { return String(flat.prefix(200)) }
        return String(flat.dropFirst(shown.count).drop { $0 == " " || $0 == "." }.prefix(200))
    }
}

@Observable
final class Records {
    private(set) var items: [Record] = []
    /// Тексты держим в памяти: по ним ищут, и они видны в ленте.
    private var texts: [String: String] = [:]
    /// Удалённая запись несколько секунд ждёт, не передумает ли человек.
    private(set) var deleted: Record?
    @ObservationIgnored private var purging: Task<Void, Never>?
    private let directory: URL
    private let trash: URL

    init(directory: URL = .documentsDirectory.appending(path: "Записи")) {
        self.directory = directory
        trash = URL.temporaryDirectory.appending(path: "Удалённые \(directory.lastPathComponent)")
        try? FileManager.default.removeItem(at: trash)
        reload()
    }

    /// Файлы могли поменять снаружи, поэтому список всегда строится по папке.
    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        var found: [String: Record] = [:]
        for file in files where ["m4a", "txt"].contains(file.pathExtension) {
            let name = file.deletingPathExtension().lastPathComponent
            let date = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            var record = found[name] ?? Record(name: name, date: date)
            record.date = min(record.date, date)
            if file.pathExtension == "m4a" { record.audio = file } else { record.text = file }
            found[name] = record
        }
        texts = found.compactMapValues { $0.text.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }
        items = found.values.sorted { ($0.date, $0.name) > ($1.date, $1.name) }
    }

    func title(of record: Record) -> String { record.title(text: text(of: record)) }

    /// Текст карточки. При поиске — место, где слово нашлось.
    func preview(of record: Record, matching query: String) -> String {
        let text = text(of: record)
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return record.preview(text: text) }
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let found = flat.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        else { return record.preview(text: text) }
        let before = flat[..<found.lowerBound]
        guard before.count > 30 else { return String(flat.prefix(200)) }
        let start = before.suffix(30).firstIndex(of: " ").map(flat.index(after:)) ?? found.lowerBound
        return "…" + flat[start...].prefix(200)
    }

    /// Лента по дням, свежие сверху.
    func days(matching query: String) -> [(day: Date, records: [Record])] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = query.isEmpty ? items : items.filter {
            $0.name.localizedStandardContains(query) || text(of: $0).localizedStandardContains(query)
        }
        return Dictionary(grouping: found) { Calendar.current.startOfDay(for: $0.date) }
            .map { (day: $0.key, records: $0.value) }.sorted { $0.day > $1.day }
    }

    /// `name` пустой — запись назовётся по дате.
    @discardableResult
    func add(name: String = "", date: Date = .now, text: String, audio source: URL? = nil,
             timing: [TimedWord] = []) async throws -> Record? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Сжимаем во временный файл: в папке не должно появиться недописанное.
        let temp = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: temp) }
        if let source { try await Self.compress(source, to: temp) }
        let cleaned = Self.clean(name)
        let name = freeName(cleaned.isEmpty ? Self.title(date) : cleaned)
        if !text.isEmpty { try write(text, to: url(name, "txt"), date: date) }
        if source != nil {
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: temp.path(percentEncoded: false))
            try FileManager.default.moveItem(at: temp, to: url(name, "m4a"))
            // Без времени слов запись остаётся полноценной, только текст не идёт за звуком.
            if !timing.isEmpty { try? JSONEncoder().encode(timing).write(to: timingFile(name), options: .atomic) }
        }
        reload()
        return items.first { $0.name == name }
    }

    func text(of record: Record) -> String {
        texts[record.name] ?? ""
    }

    /// Когда произнесено каждое слово. Пусто у записей, сделанных до появления этой возможности.
    func timing(of record: Record) -> [TimedWord] {
        (try? Data(contentsOf: timingFile(record.name))).flatMap { try? JSONDecoder().decode([TimedWord].self, from: $0) } ?? []
    }

    func setText(_ text: String, of record: Record) throws {
        // Правка сохраняется на каждую букву, поэтому всю папку заново не читаем.
        try write(text, to: url(record.name, "txt"), date: record.date)
        texts[record.name] = text
        if let i = items.firstIndex(where: { $0.name == record.name }) { items[i].text = url(record.name, "txt") }
    }

    /// Возвращает переименованную запись: имя могло занять другую, тогда добавится номер.
    func rename(_ record: Record, to newName: String) throws -> Record {
        let clean = Self.clean(newName)
        guard !clean.isEmpty, clean != record.name else { return record }
        let name = freeName(clean)
        var moved: [(from: URL, to: URL)] = []
        do {
            for file in record.files {
                let target = url(name, file.pathExtension)
                try FileManager.default.moveItem(at: file, to: target)
                moved.append((file, target))
            }
        } catch {
            for (from, to) in moved { try? FileManager.default.moveItem(at: to, to: from) }
            throw error
        }
        try? FileManager.default.moveItem(at: timingFile(record.name), to: timingFile(name))
        reload()
        return items.first { $0.name == name } ?? record
    }

    func delete(_ record: Record) throws {
        purge()
        defer { reload() }
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try move(record.files) { trash.appending(path: $0.lastPathComponent) }
        try? FileManager.default.moveItem(at: timingFile(record.name), to: trash.appending(path: timingFile(record.name).lastPathComponent))
        deleted = record
        purging = Task {
            // С VoiceOver до кнопки добираются дольше.
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 20 : Self.undoTime))
            if !Task.isCancelled { purge() }
        }
    }

    static let undoTime = 6.0

    func undoDelete() throws {
        guard let record = deleted else { return }
        purging?.cancel()
        defer { reload() }
        // Имя за эти секунды могла занять новая запись.
        let name = freeName(record.name)
        try move(record.files.map { trash.appending(path: $0.lastPathComponent) }) { file in
            url(name, file.pathExtension)
        }
        try? FileManager.default.moveItem(at: trash.appending(path: timingFile(record.name).lastPathComponent), to: timingFile(name))
        deleted = nil
    }

    /// Стирает удалённое насовсем.
    func purge() {
        purging?.cancel()
        deleted = nil
        try? FileManager.default.removeItem(at: trash)
    }

    /// Или все файлы, или ни одного.
    private func move(_ files: [URL], destination: (URL) -> URL) throws {
        var moved: [(from: URL, to: URL)] = []
        do {
            for file in files {
                let target = destination(file)
                try FileManager.default.moveItem(at: file, to: target)
                moved.append((file, target))
            }
        } catch {
            for (from, to) in moved { try? FileManager.default.moveItem(at: to, to: from) }
            throw error
        }
    }

    /// Точка в начале имени прячет файл в приложении «Файлы».
    private func timingFile(_ name: String) -> URL { directory.appending(path: ".\(name).words") }

    private func url(_ name: String, _ ext: String) -> URL { directory.appending(path: "\(name).\(ext)") }

    private func write(_ text: String, to url: URL, date: Date) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
        // Правка создаёт файл заново, а запись должна остаться на своём месте в списке.
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: url.path(percentEncoded: false))
    }

    private func freeName(_ wanted: String) -> String {
        let base = Self.clean(wanted)
        func isFree(_ name: String) -> Bool {
            // После удаления через «Файлы» могли остаться старые метки времени.
            ![url(name, "m4a"), url(name, "txt"), timingFile(name)].contains {
                FileManager.default.fileExists(atPath: $0.path(percentEncoded: false))
            }
        }
        if isFree(base) { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first(where: isFree)!
    }

    private static func clean(_ name: String) -> String {
        let text = name.replacing(#/[\/:\\\n]/#, with: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
        return String(text.prefix(80))
    }

    private static func title(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }

    /// AAC 32 кбит/с: для речи хватает, час занимает около 15 МБ.
    @concurrent private nonisolated static func compress(_ source: URL, to target: URL) async throws {
        let reader = try AudioReader(url: source)
        let file = try AVAudioFile(forWriting: target, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioReader.sampleRate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        while let samples = try reader.next() {
            let buffer = AVAudioPCMBuffer(pcmFormat: Recording.format, frameCapacity: AVAudioFrameCount(samples.count))!
            buffer.frameLength = AVAudioFrameCount(samples.count)
            buffer.floatChannelData![0].update(from: samples, count: samples.count)
            try file.write(from: buffer)
        }
        file.close()
    }
}

extension String {
    /// Все места, где встречается слово, без учёта регистра.
    nonisolated func matches(of query: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = [], start = startIndex
        while !query.isEmpty, let range = range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: start..<endIndex, locale: .current) {
            found.append(range)
            start = range.upperBound
        }
        return found
    }

    /// Найденное выделено.
    func highlighted(_ query: String) -> AttributedString {
        var result = AttributedString(), start = startIndex
        for range in matches(of: query.trimmingCharacters(in: .whitespacesAndNewlines)) {
            var match = AttributedString(self[range])
            match.foregroundColor = .onFlame
            match.backgroundColor = .flame
            result += AttributedString(self[start..<range.lowerBound]) + match
            start = range.upperBound
        }
        return result + AttributedString(self[start...])
    }
}
