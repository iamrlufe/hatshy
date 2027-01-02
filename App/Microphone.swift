import AVFoundation
import Synchronization

/// Очередь между потоком звука и распознаванием.
nonisolated final class SampleQueue: Sendable {
    private struct State {
        var samples: [Float] = []
        var finished = false
        var overflow = false
    }
    private let state = Mutex(State())
    private let capacity: Int

    init(capacity: Int = 60 * AudioReader.sampleRate) { self.capacity = capacity }

    func append(_ samples: [Float]) {
        state.withLock { state in
            guard !state.finished else { return }
            guard samples.count <= capacity - state.samples.count else {
                // Расшифровку продолжим с диска. Пропускать кусок речи молча нельзя.
                state = State(finished: true, overflow: true)
                return
            }
            state.samples += samples
        }
    }
    func finish() { state.withLock { $0.finished = true } }
    func discard() { state.withLock { $0 = State(finished: true) } }

    func drain() throws -> (samples: [Float], isFinished: Bool) {
        try state.withLock { state in
            guard !state.overflow else { throw CocoaError(.fileReadTooLarge) }
            defer { state.samples = [] }
            return (state.samples, state.finished)
        }
    }
}

/// Диск и распознаватель получают одни и те же отсчёты независимо друг от друга.
nonisolated final class Recording: Sendable {
    enum Failure: Sendable { case conversion, writing, backlog }
    typealias Write = @Sendable (AVAudioFile, AVAudioPCMBuffer) throws -> Void
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(AudioReader.sampleRate),
                                      channels: 1, interleaved: false)!
    let url: URL
    let samples = SampleQueue()
    private let loudness = Mutex<Float>(0)
    var level: Float { loudness.withLock(\.self) }

    private let writer = DispatchQueue(label: "kz.rlufe.diktovka.audio", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 64)
    private let file: Mutex<AVAudioFile?>
    private let writeBuffer: Write
    private let firstFailure = Mutex<Failure?>(nil)
    private let saved = Mutex<Int64>(0)
    var failure: Failure? { firstFailure.withLock(\.self) }
    var savedFrames: Int64 { saved.withLock(\.self) }

    init(url: URL, writeBuffer: @escaping Write = { try $0.write(from: $1) }) throws {
        self.url = url
        self.writeBuffer = writeBuffer
        file = Mutex(try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioReader.sampleRate,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        ], commonFormat: .pcmFormatFloat32, interleaved: false))
    }

    func fail(_ reason: Failure) {
        firstFailure.withLock { if $0 == nil { $0 = reason } }
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        guard failure == nil, buffer.frameLength > 0 else { return }
        let new = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        samples.append(new)
        let power = new.reduce(0) { $0 + $1 * $1 } / Float(new.count)
        loudness.withLock { $0 = min(max((10 * log10(max(power, 1e-9)) + 50) / 40, 0), 1) }
        // Обработчик микрофона не ждёт файловую систему. Не накапливаем буферы без ограничения.
        guard slots.wait(timeout: .now()) == .success else { return fail(.backlog) }
        writer.async { [self] in
            defer { slots.signal() }
            guard failure != .writing else { return }
            let frames = AVAudioFrameCount(new.count)
            guard let copy = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: frames) else { return fail(.writing) }
            copy.frameLength = frames
            copy.floatChannelData![0].update(from: new, count: new.count)
            do {
                try file.withLock { file in
                    guard let file else { throw CocoaError(.fileWriteUnknown) }
                    try writeBuffer(file, copy)
                }
                saved.withLock { $0 += Int64(frames) }
            } catch { fail(.writing) }
        }
    }

    /// Микрофон уже отсоединён. Сначала завершаем очередь записи, затем открываем файл для чтения.
    func finish() {
        writer.async { [self] in
            file.withLock { $0?.close(); $0 = nil }
            if (try? AVAudioFile(forReading: url).length) != savedFrames { fail(.writing) }
            samples.finish()
        }
    }

    func waitForFile() async {
        await withCheckedContinuation { continuation in
            writer.async { continuation.resume() }
        }
    }
}

/// Микрофон. Может работать вхолостую между диктовками: включить его из фона iOS не даёт,
/// а вот начать запись при уже включённом можно. Звук вхолостую сразу выбрасывается.
final class Microphone {
    private let engine = AVAudioEngine()
    private let current = CurrentRecording()
    private var observer: (any NSObjectProtocol)?
    private(set) var isOn = false
    var onFailure: () -> Void = {}

    func turnOn() throws {
        guard !isOn else { return }
        try AVAudioSession.sharedInstance().setCategory(.record)
        // Иначе, пока микрофон наготове, iOS глушит щелчки и вибрацию клавиатуры.
        try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
        try AVAudioSession.sharedInstance().setActive(true)
        do { try start() } catch {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        isOn = true
        // Подключили или сняли наушники: движок остановился, запускаем с новым форматом.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isOn else { return }
                do { try self.start() } catch { self.onFailure() }
            }
        }
    }

    func turnOff() {
        guard isOn else { return }
        isOn = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        observer.map(NotificationCenter.default.removeObserver)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func begin(_ recording: Recording) { current.value.withLock { $0 = recording } }

    func end() {
        let recording = current.value.withLock { value in
            defer { value = nil }
            return value
        }
        recording?.finish()
    }

    private nonisolated final class CurrentRecording: Sendable {
        let value = Mutex<Recording?>(nil)
    }

    private func start() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let converter = AVAudioConverter(from: format, to: Recording.format) else {
            throw CocoaError(.featureUnsupported)
        }
        converter.downmix = true
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(converter, current))
        engine.prepare()
        try engine.start()
    }

    private nonisolated static func tap(_ converter: AVAudioConverter, _ current: CurrentRecording) -> AVAudioNodeTapBlock {
        { input, _ in
            // Под замком, чтобы после `end()` в запись уже ничего не попало.
            current.value.withLock { recording in
                guard let recording else { return }
                let ratio = Recording.format.sampleRate / input.format.sampleRate
                guard let output = AVAudioPCMBuffer(pcmFormat: Recording.format,
                                                    frameCapacity: AVAudioFrameCount(Double(input.frameLength) * ratio) + 64) else { return recording.fail(.conversion) }
                nonisolated(unsafe) var pending: AVAudioPCMBuffer? = input
                var error: NSError?
                let status = converter.convert(to: output, error: &error) { _, status in
                    defer { pending = nil }
                    status.pointee = pending == nil ? .noDataNow : .haveData
                    return pending
                }
                guard error == nil, status != .error else { return recording.fail(.conversion) }
                if output.frameLength > 0 { recording.write(output) }
            }
        }
    }
}
