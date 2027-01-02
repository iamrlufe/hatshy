import AVFoundation
import SwiftUI

@Observable
final class Player {
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var levels = [Float](repeating: 0, count: Player.bars)
    private(set) var rate: Float = 1
    var error: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ownsSession = false
    @ObservationIgnored private let model: AppModel
    private static let bars = 44, rates: [Float] = [1, 1.5, 2]

    init(model: AppModel) { self.model = model }

    var isReady: Bool { player != nil && model.state == .idle }

    /// При переименовании файл тот же, меняется только путь.
    func load(_ url: URL) async {
        stop()
        do {
            let new = try AVAudioPlayer(contentsOf: url)
            new.enableRate = true
            new.rate = rate
            player = new
            duration = new.duration
            levels = try await Self.levels(of: url, count: Self.bars)
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            releaseSession()
            return
        }
        // Пока микрофон наготове, звук играть нельзя.
        model.turnOffMicrophone()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            ownsSession = true
            isPlaying = player.play()
            if !isPlaying { releaseSession() }
        } catch { self.error = error.localizedDescription }
    }

    func seek(_ to: Double) {
        time = min(max(to, 0), duration)
        // Ровно в конце плеер сам перескакивает в начало.
        player?.currentTime = min(time, max(duration - 0.05, 0))
    }

    func nextRate() {
        rate = Self.rates[(Self.rates.firstIndex(of: rate)! + 1) % Self.rates.count]
        player?.rate = rate
    }

    /// Обновляет время, пока играет.
    func follow() async {
        while isPlaying, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            guard let player, isPlaying else { return }
            if player.isPlaying { time = player.currentTime } else { stop() }
        }
    }

    func stop() {
        time = 0
        player?.stop()
        player?.currentTime = 0
        isPlaying = false
        releaseSession()
    }

    private func releaseSession() {
        guard ownsSession else { return }
        ownsSession = false
        // Если уже началась новая диктовка, сессия занята ею.
        if model.state == .idle, model.standbyUntil == nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// Громкость частей записи от 0 до 1, самая громкая — 1.
    @concurrent nonisolated static func levels(of url: URL, count: Int) async throws -> [Float] {
        let reader = try AudioReader(url: url)
        let part = max(1, Int(reader.duration * Double(AudioReader.sampleRate)) / count)
        var sums = [Float](repeating: 0, count: count), position = 0
        while let samples = try reader.next() {
            try Task.checkCancellation()
            for sample in samples {
                sums[min(position / part, count - 1)] += sample * sample
                position += 1
            }
        }
        let loudness = sums.map { ($0 / Float(part)).squareRoot() }
        let loudest = loudness.max() ?? 0
        return loudest > 0 ? loudness.map { $0 / loudest } : loudness
    }
}

/// Плеер, у которого перемотка — сам рисунок звука.
struct WavePlayer: View {
    let player: Player

    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                    .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(player.isPlaying ? tr("Пауза") : tr("Слушать")).disabled(!player.isReady)
            GeometryReader { geometry in
                Bars(levels: player.levels, played: player.duration > 0 ? player.time / player.duration : 0)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                        player.seek($0.location.x / geometry.size.width * player.duration)
                    })
            }
            .frame(height: 36)
            .accessibilityElement()
            .accessibilityLabel("Место в записи")
            .accessibilityValue(Text(Duration.seconds(player.time), format: .time(pattern: .minuteSecond)))
            .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 5 : -5)) }
            VStack(spacing: 0) {
                Text(Duration.seconds(player.time > 0 ? player.time : player.duration), format: .time(pattern: .minuteSecond))
                    .font(.caption).foregroundStyle(.secondary)
                Button(player.rate.formatted(.number.locale(Interface.shared.language.locale)) + "×") { player.nextRate() }
                    .font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 32).contentShape(.rect)
                    .accessibilityLabel("Скорость \(player.rate.formatted(.number.locale(Interface.shared.language.locale)))")
            }
            .monospacedDigit()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glass(.rect(cornerRadius: 32))
        .task(id: player.isPlaying) { await player.follow() }
    }
}
