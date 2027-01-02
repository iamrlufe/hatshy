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
    private static let bars = 68
    static let rates: [Float] = [0.75, 1, 1.5, 2]

    init(model: AppModel) { self.model = model }

    var isReady: Bool { player != nil && model.state == .idle }

    /// При переименовании файл тот же, меняется только путь.
    func load(_ url: URL) async {
        stop()
        player = nil
        duration = 0
        levels = [Float](repeating: 0, count: Self.bars)
        do {
            let new = try AVAudioPlayer(contentsOf: url)
            new.enableRate = true
            new.rate = rate
            player = new
            duration = new.duration
            let loaded = try await Self.levels(of: url, count: Self.bars)
            guard !Task.isCancelled, player === new else { return }
            levels = loaded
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

    func setRate(_ rate: Float) {
        guard Self.rates.contains(rate) else { return }
        self.rate = rate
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

/// Дорожка остаётся контрастной, на стекле расположены только кнопки.
struct WavePlayer: View {
    let player: Player

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                let progress = player.duration > 0 ? player.time / player.duration : 0
                Bars(levels: player.levels, played: progress, playedColor: .flame,
                     remainingColor: Color(red: 0.58, green: 0.76, blue: 1))
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white).frame(width: 2)
                            .offset(x: max(0, g.size.width - 2) * progress)
                    }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                        guard g.size.width > 0 else { return }
                        player.seek($0.location.x / g.size.width * player.duration)
                    })
            }
            .frame(height: 44)
            .accessibilityElement()
            .accessibilityLabel("Место в записи")
            .accessibilityValue(Text(Duration.seconds(player.time), format: .time(pattern: .minuteSecond)))
            .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 5 : -5)) }
            HStack {
                Text(Duration.seconds(player.time), format: .time(pattern: .minuteSecond))
                Spacer()
                Text(Duration.seconds(player.duration), format: .time(pattern: .minuteSecond))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.white)
            HStack(spacing: 8) {
                Button { player.seek(player.time - 10) } label: {
                    Image(systemName: "gobackward.10").frame(width: 44, height: 44).glass(.circle)
                }
                .accessibilityLabel("Назад на 10 секунд")
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2).foregroundStyle(Color.onFlame)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 54, height: 54).glass(.circle, tint: .flame)
                }
                .accessibilityLabel(player.isPlaying ? tr("Пауза") : tr("Слушать"))
                Button { player.seek(player.time + 10) } label: {
                    Image(systemName: "goforward.10").frame(width: 44, height: 44).glass(.circle)
                }
                .accessibilityLabel("Вперёд на 10 секунд")
                Spacer(minLength: 0)
                Menu {
                    Picker(selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                        ForEach(Player.rates, id: \.self) { rate in
                            Text(speed(rate) + "×").tag(rate)
                        }
                    } label: { Text("Скорость воспроизведения") }
                    .pickerStyle(.inline)
                } label: {
                    Text(speed(player.rate) + "×").font(.subheadline.bold().monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .frame(minWidth: 50, minHeight: 44).padding(.horizontal, 5)
                        .glass()
                }
                .accessibilityLabel("Скорость \(speed(player.rate))")
                .menuStyle(.button)
            }
            .font(.title3).buttonStyle(.plain).glassControls()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.24, blue: 0.46), Color(red: 0.06, green: 0.14, blue: 0.27)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
        .disabled(!player.isReady)
        .task(id: player.isPlaying) { await player.follow() }
    }

    private func speed(_ rate: Float) -> String {
        rate.formatted(.number.locale(Interface.shared.language.locale))
    }
}
