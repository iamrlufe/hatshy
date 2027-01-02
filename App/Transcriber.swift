import Foundation
import SherpaOnnx

nonisolated extension Error {
    var transcriptionMessage: String {
        guard let failure = self as? SherpaOnnxOfflineError else { return localizedDescription }
        switch failure {
        case .recognizer: return tr("Модель не открылась. Удали её в настройках и скачай заново.")
        case .voiceActivityDetector, .speechSegment: return tr("Не удалось определить паузы в речи.")
        default: return tr("Не удалось распознать речь.")
        }
    }
}

nonisolated struct Stats {
    var audio = 0.0
    var loading = 0.0
    var decoding = 0.0
    var chunks = 0
}

nonisolated private enum Engine {
    case main(SherpaOnnxOfflineRecognizer), light(LightRecognizer)

    func decode(_ samples: [Float], isFinal: Bool) throws -> Phrase {
        switch self {
        case .main(let recognizer):
            let result = try recognizer.decode(samples: samples)
            return Phrase(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines), tokens: result.tokens, times: result.timestamps)
        case .light(let recognizer): return try recognizer.decode(samples, isFinal: isFinal)
        }
    }
}

private nonisolated extension SherpaOnnxOfflineRecognitionResult {
    /// В обёртке sherpa этого поля нет, хотя библиотека его отдаёт.
    var tokens: [String] {
        guard let pieces = result.pointee.tokens_arr else { return [] }
        return (0..<count).map { pieces[$0].map { String(cString: $0) } ?? "" }
    }
}

actor Transcriber {
    /// Модель принимает до 30 с.
    private static let maxChunk = 28 * AudioReader.sampleRate
    /// Кусок этой длины отдаётся на ближайшей паузе.
    private static let shortChunk = 8 * AudioReader.sampleRate
    private var engine: Engine?
    private var loadedFrom: URL?

    /// Режет файл по паузам и отдаёт текст кусок за куском.
    func transcribe(_ url: URL, threads: Int = 4,
                    onChunk: @MainActor @Sendable (_ phrase: Phrase, _ progress: Double) -> Void) async throws -> Stats {
        let reader = try AudioReader(url: url)
        var stats = Stats(audio: reader.duration)
        let clock = ContinuousClock()
        let loadStart = clock.now
        let language = SpeechLanguage.selected
        let engine = try load(threads: threads, language: language)
        stats.loading = (clock.now - loadStart).seconds
        let vad = try Self.makeVAD()
        // Лёгкая модель понимает один язык за раз. На смешанных записях куски по 8 с дают 9,5 % ошибок, вся запись целиком — 20,5 %.
        var chunker = Chunker(limit: Self.maxChunk)
        if case .light = engine, language == .auto { chunker.softLimit = Self.shortChunk }
        var position = 0

        while true {
            try Task.checkCancellation()
            let samples = try reader.next()
            if let samples {
                // sherpa проверяет паузу один раз на вызов, поэтому подаём окнами модели, а не секундой сразу.
                for i in stride(from: 0, to: samples.count, by: 512) {
                    vad.acceptWaveform(samples: Array(samples[i..<min(i + 512, samples.count)]))
                }
                chunker.append(samples)
            }
            while !vad.isEmpty() {
                let speech = try vad.front()
                chunker.addPause(at: speech.start + speech.n + AudioReader.sampleRate / 10)
                vad.pop()
            }
            while let chunk = chunker.next(isFinal: samples == nil) {
                let start = clock.now
                var phrase = try engine.decode(chunk, isFinal: true)
                phrase.words = phrase.shifted(by: Double(position) / Double(AudioReader.sampleRate))
                stats.decoding += (clock.now - start).seconds
                stats.chunks += 1
                position += chunk.count
                let progress = min(1, Double(position) / Double(AudioReader.sampleRate) / max(stats.audio, 0.1))
                await onChunk(phrase, progress)
            }
            if samples == nil { return stats }
        }
    }

    /// Расшифровка на ходу. `stable` можно вставлять в чужое приложение, `full` показывает и ещё не договорённое.
    func live(_ queue: SampleQueue,
              onUpdate: @MainActor @Sendable (_ stable: String, _ full: String) -> Void) async throws -> (phrase: Phrase, stats: Stats) {
        let clock = ContinuousClock()
        var stats = Stats()
        let loadStart = clock.now
        let engine = try load(threads: 4, language: .selected)
        stats.loading = (clock.now - loadStart).seconds
        let vad = try Self.makeVAD()
        // Короткие куски держат каждую повторную расшифровку дешёвой.
        var chunker = Chunker(limit: Self.maxChunk, softLimit: Self.shortChunk)
        var committed: [String] = []
        var words: [TimedWord] = []
        var position = 0
        var agreement = StableText()
        var fed = 0
        var hasNewSpeech = false
        var nextPartial = clock.now

        func decode(_ samples: [Float], isFinal: Bool) throws -> Phrase {
            let start = clock.now
            let phrase = try engine.decode(samples, isFinal: isFinal)
            stats.decoding += (clock.now - start).seconds
            return phrase
        }
        func joined(_ tail: String) -> String { (committed + [tail]).filter { !$0.isEmpty }.joined(separator: " ") }

        while true {
            try Task.checkCancellation()
            let (samples, isFinished) = try queue.drain()
            chunker.append(samples)
            for i in stride(from: 0, to: samples.count, by: 512) {
                vad.acceptWaveform(samples: Array(samples[i..<min(i + 512, samples.count)]))
                if vad.isSpeechDetected() { hasNewSpeech = true }
            }
            fed += samples.count
            if isFinished { vad.flush() }
            while !vad.isEmpty() {
                let speech = try vad.front()
                chunker.addPause(at: speech.start + speech.n + AudioReader.sampleRate / 10)
                vad.pop()
            }
            while let chunk = chunker.next(isFinal: isFinished) {
                let phrase = try decode(chunk, isFinal: true)
                committed.append(phrase.text)
                words += phrase.shifted(by: Double(position) / Double(AudioReader.sampleRate))
                position += chunk.count
                stats.chunks += 1
                agreement.reset()
                await onUpdate(joined(""), joined(""))
            }
            if isFinished {
                stats.audio = Double(fed) / Double(AudioReader.sampleRate)
                return (Phrase(text: joined(""), words: words), stats)
            }
            if hasNewSpeech, clock.now >= nextPartial, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue {
                hasNewSpeech = false
                let text = try decode(chunker.pending, isFinal: false).text
                await onUpdate(joined(agreement.update(text)), joined(text))
                // Замер на iPhone 16 Pro Max: 113 с в фоне при загрузке 213 % iOS не закрыла приложение.
                nextPartial = clock.now + .seconds(0.4)
            }
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    func unload() { engine = nil }

    private func load(threads: Int, language: SpeechLanguage) throws -> Engine {
        let directory = ModelKind.activeDirectory
        if loadedFrom != directory { engine = nil } // Две модели сразу в память могут не поместиться.
        loadedFrom = directory
        if directory == ModelKind.light.directory {
            let light = if case .light(let loaded) = engine { loaded } else { LightRecognizer(directory: directory, threads: 2) }
            try light.begin(language)
            engine = .light(light)
            return .light(light)
        }
        if let engine { return engine }
        let path = { (name: String) in directory.appending(path: name).path(percentEncoded: false) }
        var config = sherpaOnnxOfflineRecognizerConfig(
            featConfig: sherpaOnnxFeatureConfig(sampleRate: AudioReader.sampleRate, featureDim: 80),
            modelConfig: sherpaOnnxOfflineModelConfig(
                tokens: path("tokens.txt"),
                transducer: sherpaOnnxOfflineTransducerModelConfig(
                    encoder: path("encoder.int8.onnx"), decoder: path("decoder.onnx"), joiner: path("joiner.onnx")),
                numThreads: threads,
                modelType: "nemo_transducer"))
        let new = try Engine.main(SherpaOnnxOfflineRecognizer(config: &config))
        engine = new
        return new
    }

    static func makeVAD(
        modelPath: String? = Bundle.main.path(forResource: "silero_vad", ofType: "onnx")
    ) throws -> SherpaOnnxVoiceActivityDetectorWrapper {
        guard let path = modelPath else {
            throw SherpaOnnxOfflineError.voiceActivityDetector
        }
        var config = sherpaOnnxVadModelConfig(sileroVad: sherpaOnnxSileroVadModelConfig(
            model: path,
            minSilenceDuration: 0.2, minSpeechDuration: 0.25, maxSpeechDuration: 20))
        return try SherpaOnnxVoiceActivityDetectorWrapper(config: &config, buffer_size_in_seconds: 60)
    }
}

nonisolated extension Duration {
    var seconds: Double { self / .seconds(1) }
}
