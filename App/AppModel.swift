import AVFoundation
import UIKit

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}

@Observable
final class AppModel {
    enum State: Equatable { case idle, recording(since: Date), transcribing(Double) }

    let store = ModelStore()
    let records = Records(loadImmediately: false)
    private(set) var state = State.idle
    private(set) var stats: String?
    private(set) var savedRecordings: [URL] = []
    /// Диктовка, начатая с клавиатуры: результат нужно отдать ей.
    private(set) var handoff: Handoff.Status?
    /// До этого времени микрофон остаётся включённым, чтобы диктовать с клавиатуры без перехода в приложение.
    private(set) var standbyUntil: Date?
    /// Раньше был вариант 0 («не держать»): без ожидания клавиатуре нечем диктовать, поэтому он стал 15.
    var standbyMinutes = UserDefaults.standard.integer(forKey: "standbyMinutes").nonZero ?? 15 {
        didSet {
            UserDefaults.standard.set(standbyMinutes, forKey: "standbyMinutes")
            if standbyUntil != nil { standbyUntil = .now + Double(standbyMinutes) * 60 }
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
    @ObservationIgnored private var processing: Task<Void, Never>?
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    private static let recordings = AudioSource.recordings

    init() {
        // Модель уже стоит при запуске: приложением пользовались до появления знакомства.
        #if DEBUG
        // Проверка знакомства на телефоне, где модель уже стоит: FORCE_WELCOME=1 в окружении запуска.
        let isWelcomeForced = ProcessInfo.processInfo.environment["FORCE_WELCOME"] != nil
        // OPEN_AUDIO=/путь/к/файлу: расшифровать файл сразу после запуска, чтобы посмотреть серые строки.
        if let path = ProcessInfo.processInfo.environment["OPEN_AUDIO"] {
            Task { try? await Task.sleep(for: .seconds(4)); open(URL(fileURLWithPath: path), source: .picker) }
        }
        #else
        let isWelcomeForced = false
        #endif
        if store.isReady, !isWelcomeForced { UserDefaults.standard.set(true, forKey: "didWelcome") }
        refreshSaved()
        Handoff.shared?.purgeExpired()
        // До ленты записей весь текст копился на главном экране: сохраняем его один раз.
        if let old = UserDefaults.standard.string(forKey: "text") {
            Task {
                do {
                    if !old.isEmpty { try await records.add(name: tr("Прежний текст"), text: old) }
                    UserDefaults.standard.removeObject(forKey: "text")
                } catch { self.error = tr("Не удалось сохранить прежний текст: \(error.localizedDescription)") }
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
        await beginRecording()
    }

    private func beginRecording(for request: UUID? = nil) async {
        guard state == .idle else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = tr("Нет доступа к микрофону. Включи его: Настройки → Приложения → Хатшы.")
            return
        }
        guard state == .idle else { return }
        do {
            try microphone.turnOn()
            try startRecording()
            if let request { follow(request) }
        } catch {
            if standbyUntil == nil { microphone.turnOff() }
            self.error = tr("Не удалось начать запись: \(error.localizedDescription)")
        }
    }

    /// Кнопка «Включить микрофон»: клавиатуре нельзя открывать приложение, поэтому микрофон наготове включается здесь.
    func enableStandby() async {
        guard state == .idle, standbyUntil == nil else { return }
        guard Handoff.shared != nil else { error = CocoaError(.fileWriteNoPermission).localizedDescription; return }
        guard store.isReady else { error = tr("Сначала скачай модель."); return }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = tr("Нет доступа к микрофону. Включи его: Настройки → Приложения → Хатшы.")
            return
        }
        guard state == .idle, standbyUntil == nil else { return }
        do {
            try microphone.turnOn()
            standbyUntil = .now + Double(standbyMinutes) * 60
            if !isServingKeyboard { Task { await serveKeyboard() } }
        } catch {
            microphone.turnOff()
            self.error = tr("Не удалось включить микрофон: \(error.localizedDescription)")
        }
    }

    /// Микрофон к этому моменту уже включён.
    private func startRecording() throws {
        try FileManager.default.createDirectory(at: Self.recordings, withIntermediateDirectories: true)
        // Пишем сразу на диск: если система закроет приложение, запись останется.
        let recording = try Recording(url: Self.recordings.appending(path: "\(Int(Date.now.timeIntervalSince1970 * 1000)).caf"))
        // Таймер и команды предыдущего ожидания не должны прервать новую запись.
        if standbyUntil != nil { endStandby() }
        microphone.begin(recording)
        let since = Date.now
        state = .recording(since: since)
        processing = Task { await transcribeLive(recording) }
        levels = Self.silence
        Task {
            // Таймер прошлой записи не должен остановить уже начатую следующую.
            while state == .recording(since: since) {
                if recording.failure != nil {
                    turnOffMicrophone()
                    break
                }
                // В фоне волну никто не видит.
                if UIApplication.shared.applicationState == .active { levels = levels.dropFirst() + [recording.level] }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func stopRecording() {
        guard case .recording = state else { return }
        // Берём время у системы до того, как микрофон выключится и приложение смогут заморозить.
        beginBackgroundWork()
        microphone.end()
        state = .transcribing(0)
        handoff?.phase = .transcribing
        if handoff != nil, standbyMinutes > 0 { standbyUntil = .now + Double(standbyMinutes) * 60 }
        if standbyUntil == nil { microphone.turnOff() }
    }

    /// Звонок, сбой микрофона или кнопка «Выключить»: ожидание заканчивается, начатая запись расшифровывается.
    func turnOffMicrophone() {
        stopRecording()
        microphone.turnOff()
        endStandby()
    }

    private func endStandby() {
        standbyUntil = nil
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
            try Task.checkCancellation()
        } catch {
            // После отказа распознавателя звук всё ещё пишется на диск до нажатия «Стоп».
            recording.samples.discard()
            while case .recording = state { try? await Task.sleep(for: .milliseconds(100)) }
            await recording.waitForFile()
            let message = recording.failure != nil || recording.savedFrames == 0
                ? tr("Запись прервалась. Часть звука могла не сохраниться.")
                : tr("Распознавание прервалось. Открой «Хатшы» и повтори расшифровку.")
            finishHandoff(.failed, message)
            self.error = message
            return endTranscribing()
        }
        let result = phrase.text
        live = result
        let isOwn = handoff == nil
        let incomplete = recording.failure != nil
        let warning = tr("Запись прервалась. Часть звука могла не сохраниться.")
        // Повреждённую диктовку не завершаем автоматической вставкой.
        let delivered: Bool
        if incomplete {
            turnOffMicrophone()
            finishHandoff(.failed, warning)
            delivered = false
            error = warning
        } else {
            delivered = finishHandoff(result.isEmpty ? .failed : .done, result.isEmpty ? tr("Речь не найдена.") : result)
        }
        let date = Self.date(of: recording.url)
        do {
            if isOwn {
                let audio = recording.savedFrames > 0 ? recording.url : nil
                opened = try await records.add(date: date, text: result, audio: audio, timing: phrase.words)
                if !incomplete, result.isEmpty {
                    error = audio == nil ? tr("Речь не найдена.") : tr("Речь не найдена. Звук сохранён в «Записях».")
                }
            }
            // При сбое клавиатуры не создаём запись чата в ленте. Оставляем доступный звук для восстановления.
            if isOwn || delivered || recording.savedFrames == 0 {
                try? FileManager.default.removeItem(at: recording.url)
            }
        } catch {
            // Если AAC не записался, оригинал останется для повторной попытки.
            if !result.isEmpty { opened = try? await records.add(date: date, text: result) }
            self.error = tr("Не удалось сохранить запись полностью. Проверь свободное место и сохранённые записи.")
        }
        self.stats = stats.summary
        endTranscribing()
    }

    private func beginBackgroundWork() {
        background = UIApplication.shared.beginBackgroundTask { [weak self] in
            guard let self else { return }
            self.processing?.cancel()
            self.endBackgroundWork()
        }
    }

    private func endBackgroundWork() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private func endTranscribing() {
        processing = nil
        state = .idle
        refreshSaved()
        endBackgroundWork()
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
    static func date(of recording: URL) -> Date {
        Double(recording.deletingPathExtension().lastPathComponent).map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now
    }

    func transcribeSaved(_ url: URL) async {
        guard savedRecordings.contains(url), AudioSource.recovery.canRemove(url) else { return }
        await transcribe(url, source: .recovery)
    }

    private func startFromKeyboard(_ url: URL) async {
        guard state == .idle, let request = Handoff.shared?.accepts(url) else { return }
        guard store.isReady else { error = tr("Сначала скачай модель."); return }
        await beginRecording(for: request)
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
                    if shared.publish(status) {
                        published = status
                    } else if case .recording = state {
                        // Не продолжаем диктовку без связи с клавиатурой.
                        turnOffMicrophone()
                    }
                }
            } else if let until = standbyUntil, state != .idle {
                // При импорте файла не запускаем диктовку и не продлеваем ожидание.
                if case .transcribing = state, shared.takeOffRequest() || until <= .now {
                    turnOffMicrophone()
                }
            } else if let until = standbyUntil, let action = shared.standbyAction(isIdle: state == .idle, until: until) {
                switch action {
                case .turnOff:
                    turnOffMicrophone()
                case .start(let request):
                    do {
                        try startRecording()
                        follow(request)
                    } catch {
                        shared.publish(.init(request: request, phase: .failed, startedAt: .now,
                                             text: tr("Не удалось начать запись. Открой «Хатшы».")))
                    }
                case .wait:
                    if Date.now.timeIntervalSince(standbyPublished) > 1 {
                        shared.publishStandby()
                        standbyPublished = .now
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    @discardableResult
    private func finishHandoff(_ phase: Handoff.Status.Phase, _ text: String) -> Bool {
        guard var status = handoff else { return true }
        handoff = nil
        status.phase = phase
        status.text = text
        status.updatedAt = .now
        if Handoff.shared?.publish(status) != true, phase == .done {
            error = tr("Не удалось передать текст клавиатуре. Повтори расшифровку сохранённой записи.")
            return false
        }
        return true
    }

    func open(_ url: URL, source: AudioSource = .openURL) {
        guard url.isFileURL else { Task { await startFromKeyboard(url) }; return }
        Task { await transcribe(url, source: source) }
    }

    private func transcribe(_ url: URL, source: AudioSource) async {
        guard store.isReady else { error = tr("Сначала скачай модель, потом открой файл ещё раз."); return }
        guard state == .idle else { error = tr("Дождись конца текущей работы и открой файл ещё раз."); return }
        state = .transcribing(0)
        live = ""
        beginBackgroundWork()
        let task = Task { await transcribeFile(url, source: source) }
        processing = task
        await task.value
        endTranscribing()
    }

    private func transcribeFile(_ url: URL, source: AudioSource) async {
        let isRecording = source == .recovery
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var words: [TimedWord] = []
        do {
            let result = try await transcriber.transcribe(url) { phrase, progress in
                self.state = .transcribing(progress)
                guard !phrase.text.isEmpty else { return }
                words += phrase.words
                self.live += (self.live.isEmpty ? "" : " ") + phrase.text
            }
            try Task.checkCancellation()
            let fresh = live
            if isRecording {
                opened = try await records.add(date: Self.date(of: url), text: fresh, audio: url, timing: words)
            } else if !fresh.isEmpty {
                opened = try await records.add(name: url.deletingPathExtension().lastPathComponent, text: fresh)
            }
            if fresh.isEmpty { error = isRecording ? tr("Речь не найдена. Звук сохранён в «Записях».") : tr("Речь не найдена.") }
            if source.canRemove(url), !isRecording || opened != nil {
                try? FileManager.default.removeItem(at: url)
            }
            stats = result.summary
        } catch {
            self.error = tr("Не удалось расшифровать: \(error.transcriptionMessage)")
        }
    }

    private func refreshSaved() {
        savedRecordings = ((try? FileManager.default.contentsOfDirectory(at: Self.recordings, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "caf" && !$0.hasDirectoryPath }
            .sorted { $0.path() < $1.path() }
    }
}

extension Stats {
    var summary: String {
        let speed = decoding > 0 ? audio / decoding : 0
        return String(format: tr("%.0f с аудио за %.1f с (×%.1f), загрузка модели %.1f с, память %d МБ"),
                      audio, decoding, speed, loading, Memory.footprintMB)
    }
}
