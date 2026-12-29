import AVFoundation
import Synchronization

/// Очередь между потоком звука и распознаванием.
nonisolated final class SampleQueue: Sendable {
    private let state = Mutex<(samples: [Float], isFinished: Bool)>(([], false))

    func append(_ samples: [Float]) {
        state.withLock { if !$0.isFinished { $0.samples += samples } }
    }
    func finish() { state.withLock { $0.isFinished = true } }
    /// После отказа распознавателя очередь больше некому читать.
    func discard() { state.withLock { $0 = ([], true) } }

    /// Забирает всё накопленное.
    func drain() -> (samples: [Float], isFinished: Bool) {
        state.withLock { state in
            defer { state.samples = [] }
            return state
        }
    }
}

/// Одна запись: пишется сразу на диск (страховка) и в очередь для распознавания на ходу.
nonisolated final class Recording: Sendable {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(AudioReader.sampleRate),
                                      channels: 1, interleaved: false)!
    let url: URL
    let samples = SampleQueue()
    private let loudness = Mutex<Float>(0)
    /// Громкость последних мгновений от 0 до 1, для волны на экране.
    var level: Float { loudness.withLock(\.self) }
    private let file: Mutex<AVAudioFile?>

    init(url: URL) throws {
        self.url = url
        file = Mutex(try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioReader.sampleRate,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        ], commonFormat: .pcmFormatFloat32, interleaved: false))
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        let new = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        samples.append(new)
        let power = new.reduce(0) { $0 + $1 * $1 } / Float(max(new.count, 1))
        // Тихая комната около −50 дБ, громкая речь около −10.
        loudness.withLock { $0 = min(max((10 * log10(max(power, 1e-9)) + 50) / 40, 0), 1) }
        file.withLock { try? $0?.write(from: buffer) }
    }

    func finish() {
        file.withLock { $0 = nil }
        samples.finish()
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
                                                    frameCapacity: AVAudioFrameCount(Double(input.frameLength) * ratio) + 64) else { return }
                nonisolated(unsafe) var pending: AVAudioPCMBuffer? = input
                var error: NSError?
                converter.convert(to: output, error: &error) { _, status in
                    defer { pending = nil }
                    status.pointee = pending == nil ? .noDataNow : .haveData
                    return pending
                }
                if error == nil, output.frameLength > 0 { recording.write(output) }
            }
        }
    }
}
