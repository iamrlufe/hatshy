import AVFoundation

/// Выбранные в «Файлах» оригиналы остаются на месте, даже в папке с именем Inbox.
nonisolated enum AudioSource {
    case picker, openURL, recovery

    static let recordings = URL.applicationSupportDirectory.appending(path: "Recordings", directoryHint: .isDirectory)

    func canRemove(_ url: URL, documents: URL = .documentsDirectory) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        let directory: URL
        switch self {
        case .picker: return false
        case .recovery:
            guard url.pathExtension == "caf" else { return false }
            directory = Self.recordings.resolvingSymlinksInPath()
        case .openURL:
            directory = documents.resolvingSymlinksInPath().appending(path: "Inbox", directoryHint: .isDirectory)
        }
        let parent = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        guard parent.pathComponents == directory.pathComponents else { return false }
        return url.resolvingSymlinksInPath().deletingLastPathComponent().pathComponents == directory.pathComponents
    }
}

/// Читает любой понятный системе звуковой файл порциями: 16 кГц, моно, Float.
nonisolated final class AudioReader {
    static let sampleRate = 16_000
    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    var duration: Double { Double(file.length) / file.processingFormat.sampleRate }

    init(url: URL) throws {
        file = try AVAudioFile(forReading: url)
        guard let converter = AVAudioConverter(from: file.processingFormat, to: output) else {
            throw CocoaError(.fileReadUnknown)
        }
        converter.downmix = true
        self.converter = converter
    }

    /// Следующая порция до секунды; nil, когда файл кончился.
    func next() throws -> [Float]? {
        let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(Self.sampleRate))!
        nonisolated(unsafe) var readError: (any Error)?
        var convertError: NSError?
        let status = converter.convert(to: buffer, error: &convertError) { [file] count, status in
            status.pointee = .endOfStream
            guard file.framePosition < file.length else { return nil }
            guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
                readError = CocoaError(.fileReadUnknown)
                return nil
            }
            do { try file.read(into: input, frameCount: count) } catch { readError = error; return nil }
            guard input.frameLength > 0 else { return nil }
            status.pointee = .haveData
            return input
        }
        if let error = readError ?? convertError { throw error }
        guard status != .error else { throw CocoaError(.fileReadUnknown) }
        guard buffer.frameLength > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}
