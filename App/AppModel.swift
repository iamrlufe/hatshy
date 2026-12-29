import AVFoundation
import UIKit

@Observable
final class AppModel {
    enum State: Equatable { case idle, recording(since: Date), transcribing(Double) }

    let store = ModelStore()
    let records = Records()
    private(set) var state = State.idle
    private(set) var stats: String?
    private(set) var hasSavedRecording = false
    /// Диктовка, начатая с клавиатуры: результат нужно отдать ей.
    private(set) var handoff: Handoff.Status?
    /// До этого времени микрофон остаётся включённым, чтобы диктовать с клавиатуры без перехода в приложение.
    private(set) var standbyUntil: Date?
    /// 0 — не ждать и каждый раз открывать приложение.
    var standbyMinutes = UserDefaults.standard.object(forKey: "standbyMinutes") as? Int ?? 15 {
        didSet {
            UserDefaults.standard.set(standbyMinutes, forKey: "standbyMinutes")
            guard standbyUntil != nil else { return }
            if standbyMinutes == 0 { turnOffMicrophone() } else { standbyUntil = .now + Double(standbyMinutes) * 60 }
        }
    }
    var error: String?
    /// Что уже распознано в текущей записи.
    private(set) var live = ""
    /// Громкость голоса за последние секунды.
    private(set) var levels = AppModel.silence
    private static let silence = [Float](repeating: 0, count: 32)
    /// Только что готовая запись: экран открывает её сразу.
    var opened: Record?

    @ObservationIgnored private let transcriber = Transcriber()
    @ObservationIgnored private let microphone = Microphone()
    @ObservationIgnored private var isServingKeyboard = false
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    private static let recordings = URL.applicationSupportDirectory.appending(path: "Recordings")

    init() {
        // Модель уже стоит при запуске: приложением пользовались до появления знакомства.
        if store.isReady { UserDefaults.standard.set(true, forKey: "didWelcome") }
        refreshSaved()
        // До ленты записей весь текст копился на главном экране: сохраняем его один раз.
        if let old = UserDefaults.standard.string(forKey: "text") {
            Task {
                do {
                    if !old.isEmpty { try await records.add(name: "Прежний текст", text: old) }
                    UserDefaults.standard.removeObject(forKey: "text")
                } catch { self.error = "Не удалось сохранить прежний текст: \(error.localizedDescription)" }
            }
        }
        microphone.onFailure = { [weak self] in self?.turnOffMicrophone() }
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            // Звонок обрывает запись: расшифровываем то, что успели.
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began { self?.turnOffMicrophone() } }
        }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [transcriber] _ in
            Task { await transcriber.unload() }
        }
    }

    func toggleRecording() async {
        if case .recording = state { return stopRecording() }
        guard state == .idle else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "Нет доступа к микрофону. Включи его: Настройки → Приложения → Хатшы."
            return
        }
        do {
            try microphone.turnOn()
            try startRecording()
        } catch {
            if standbyUntil == nil { microphone.turnOff() }
            self.error = "Не удалось начать запись: \(error.localizedDescription)"
        }
    }

    /// Микрофон к этому моменту уже включён.
    private func startRecording() throws {
        try FileManager.default.createDirectory(at: Self.recordings, withIntermediateDirectories: true)
        // Пишем сразу на диск: если система закроет приложение, запись останется.
        let recording = try Recording(url: Self.recordings.appending(path: "\(Int(Date.now.timeIntervalSince1970 * 1000)).caf"))
        microphone.begin(recording)
        state = .recording(since: .now)
        Task { await transcribeLive(recording) }
        Task {
            levels = Self.silence
            while case .recording = state {
                // В фоне волну никто не видит.
                if UIApplication.shared.applicationState == .active { levels = levels.dropFirst() + [recording.level] }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func stopRecording() {
        guard case .recording = state else { return }
        // Берём время у системы до того, как микрофон выключится и приложение смогут заморозить.
        background = UIApplication.shared.beginBackgroundTask()
        microphone.end()
        state = .transcribing(0)
        handoff?.phase = .transcribing
        if handoff != nil, standbyMinutes > 0 { standbyUntil = .now + Double(standbyMinutes) * 60 }
        if standbyUntil == nil { microphone.turnOff() }
    }

    /// Звонок, сбой микрофона или кнопка «Выключить»: ожидание заканчивается, начатая запись расшифровывается.
    func turnOffMicrophone() {
        stopRecording()
        standbyUntil = nil
        microphone.turnOff()
        Handoff.shared?.endStandby()
    }

    /// Идёт всю запись; после остановки остаётся дорасшифровать только хвост.
    private func transcribeLive(_ recording: Recording) async {
        live = ""
        let phrase: Phrase, stats: Stats
        do {
            (phrase, stats) = try await transcriber.live(recording.samples) { stable, full in
                if !full.isEmpty { self.live = full }
                self.handoff?.text = stable
            }
        } catch {
            // Модель не открылась, но звук пишется: дожидаемся конца записи и оставляем её на потом.
            while case .recording = state { try? await Task.sleep(for: .milliseconds(100)) }
            finishHandoff(.failed, "Модель не открылась. Запись сохранена в приложении.")
            self.error = error.localizedDescription
            return endTranscribing()
        }
        let result = phrase.text
        live = result
        // Диктовку с клавиатуры не храним: её текст уже ушёл в чат.
        let isOwn = handoff == nil
        finishHandoff(result.isEmpty ? .failed : .done, result.isEmpty ? "Речь не найдена." : result)
        do {
            if isOwn {
                opened = try await records.add(date: Self.date(of: recording.url), text: result, audio: recording.url, timing: phrase.words)
                if result.isEmpty { error = "Речь не найдена. Звук сохранён в «Записях»." }
            }
            try? FileManager.default.removeItem(at: recording.url)
        } catch {
            self.error = "Не удалось сохранить запись: \(error.localizedDescription) Звук не потерян: нажми «Расшифровать сохранённую запись»."
        }
        self.stats = stats.summary
        endTranscribing()
    }

    private func endTranscribing() {
        state = .idle
        refreshSaved()
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    func selectModel(_ kind: ModelKind) async {
        guard state == .idle else { return }
        await transcriber.unload()
        store.select(kind)
    }

    func deleteModel(_ kind: ModelKind) async throws {
        guard state == .idle else { return }
        if store.installed == [kind] { turnOffMicrophone() }
        await transcriber.unload()
        try store.delete(kind)
    }

    /// Имя файла записи — время начала в миллисекундах.
    private static func date(of recording: URL) -> Date {
        Double(recording.deletingPathExtension().lastPathComponent).map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now
    }

    func transcribeSaved() async {
        guard let url = savedRecordings.first else { return }
        await transcribe(url, deleteAfter: true, isRecording: true)
    }

    private func startFromKeyboard(_ url: URL) async {
        guard state == .idle, let request = Handoff.shared?.accepts(url) else { return }
        guard store.isReady else { error = "Сначала скачай модель."; return }
        await toggleRecording()
        follow(request)
    }

    private func follow(_ request: UUID) {
        guard case .recording(let since) = state else { return }
        handoff = .init(request: request, phase: .recording, startedAt: since)
        if !isServingKeyboard { Task { await serveKeyboard() } }
    }

    /// Работает, пока идёт диктовка с клавиатуры или микрофон ждёт следующую: сообщает клавиатуре,
    /// что приложение живо, и выполняет её команды.
    private func serveKeyboard() async {
        guard let shared = Handoff.shared else { return }
        isServingKeyboard = true
        defer { isServingKeyboard = false }
        var published: Handoff.Status?
        var standbyPublished = Date.distantPast
        while handoff != nil || standbyUntil != nil {
            if var status = handoff {
                if case .recording = state, shared.isStopRequested(status.request) { stopRecording() }
                if published?.text != status.text || published?.phase != status.phase
                    || Date.now.timeIntervalSince(published?.updatedAt ?? .distantPast) > 1 {
                    status.updatedAt = .now
                    shared.publish(status)
                    published = status
                }
            } else if let until = standbyUntil {
                if state == .idle, let request = shared.takeStartRequest() {
                    do {
                        try startRecording()
                        follow(request)
                    } catch {
                        shared.publish(.init(request: request, phase: .failed, startedAt: .now,
                                             text: "Не удалось начать запись. Открой «Хатшы»."))
                    }
                } else if shared.takeOffRequest() || until < .now {
                    turnOffMicrophone()
                } else if state == .idle, Date.now.timeIntervalSince(standbyPublished) > 1 {
                    shared.publishStandby()
                    standbyPublished = .now
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func finishHandoff(_ phase: Handoff.Status.Phase, _ text: String) {
        guard var status = handoff else { return }
        handoff = nil
        status.phase = phase
        status.text = text
        status.updatedAt = .now
        Handoff.shared?.publish(status)
    }

    func open(_ url: URL) {
        guard url.isFileURL else { Task { await startFromKeyboard(url) }; return }
        let inbox = url.path().contains("/Inbox/")
        Task { await transcribe(url, deleteAfter: inbox) }
    }

    private func transcribe(_ url: URL, deleteAfter: Bool, isRecording: Bool = false) async {
        guard store.isReady else { error = "Сначала скачай модель, потом открой файл ещё раз."; return }
        guard state == .idle else { error = "Дождись конца текущей работы и открой файл ещё раз."; return }
        let scoped = url.startAccessingSecurityScopedResource()
        let background = UIApplication.shared.beginBackgroundTask()
        live = ""
        state = .transcribing(0)
        handoff?.phase = .transcribing
        var words: [TimedWord] = []
        do {
            let result = try await transcriber.transcribe(url) { phrase, progress in
                self.state = .transcribing(progress)
                guard !phrase.text.isEmpty else { return }
                words += phrase.words
                self.live += (self.live.isEmpty ? "" : " ") + phrase.text
            }
            let fresh = live
            if isRecording {
                opened = try await records.add(date: Self.date(of: url), text: fresh, audio: url, timing: words)
            } else if !fresh.isEmpty {
                opened = try await records.add(name: url.deletingPathExtension().lastPathComponent, text: fresh)
            }
            if fresh.isEmpty { error = isRecording ? "Речь не найдена. Звук сохранён в «Записях»." : "Речь не найдена." }
            finishHandoff(fresh.isEmpty ? .failed : .done, fresh.isEmpty ? "Речь не найдена." : fresh)
            if deleteAfter { try? FileManager.default.removeItem(at: url) }
            stats = result.summary
        } catch {
            self.error = "Не удалось расшифровать: \(error.localizedDescription)"
            finishHandoff(.failed, "Не удалось расшифровать. Запись сохранена в приложении.")
        }
        state = .idle
        refreshSaved()
        if scoped { url.stopAccessingSecurityScopedResource() }
        UIApplication.shared.endBackgroundTask(background)
    }

    private var savedRecordings: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: Self.recordings, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.path() < $1.path() }
    }

    private func refreshSaved() { hasSavedRecording = !savedRecordings.isEmpty }
}

extension Stats {
    var summary: String {
        let speed = decoding > 0 ? audio / decoding : 0
        return String(format: "%.0f с аудио за %.1f с (×%.1f), загрузка модели %.1f с, память %d МБ",
                      audio, decoding, speed, loading, Memory.footprintMB)
    }
}
