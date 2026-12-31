import Foundation

/// Обмен между клавиатурой и приложением через файлы общей папки App Group.
/// Клавиатура пишет `request` и `stop`, приложение пишет `status`, поэтому они не затирают друг друга.
nonisolated struct Handoff {
    struct Status: Codable, Equatable {
        enum Phase: String, Codable { case recording, transcribing, done, failed }
        var request: UUID
        var phase: Phase
        var startedAt: Date
        var updatedAt = Date.now
        /// Текст, распознанный к этому моменту, или объяснение ошибки.
        var text = ""

        /// Приложение обновляет статус раз в секунду; тишина значит, что его закрыла система.
        func isStalled(now: Date = .now) -> Bool {
            (phase == .recording || phase == .transcribing) && now.timeIntervalSince(updatedAt) > 5
        }
        /// Старый текст сам не вставляется: курсор мог оказаться уже в другом чате.
        func canAutoInsert(now: Date = .now) -> Bool {
            phase == .done && (0..<60).contains(now.timeIntervalSince(updatedAt))
        }
    }

    let directory: URL

    static let shared = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: "group.kz.rlufe.diktovka")
        .map { Handoff(directory: $0) }

    private var requestFile: URL { directory.appending(path: "request.json") }
    private var stopFile: URL { directory.appending(path: "stop.json") }
    private var startFile: URL { directory.appending(path: "start.json") }
    private var offFile: URL { directory.appending(path: "off.json") }
    private var standbyFile: URL { directory.appending(path: "standby.json") }
    private var forgetFile: URL { directory.appending(path: "forget.json") }
    private var insertedFile: URL { directory.appending(path: "inserted.json") }
    private var statusFile: URL { directory.appending(path: "status.json") }

    // MARK: Клавиатура

    /// Номер ожидаемой диктовки. По нему приложение отличает свою клавиатуру от чужой ссылки, включающей микрофон.
    func currentRequest() throws -> UUID {
        if let id: UUID = read(requestFile) { return id }
        let id = UUID()
        try write(id, to: requestFile)
        return id
    }

    static func url(for request: UUID) -> URL { URL(string: "diktovka://record?id=\(request.uuidString)")! }

    func requestStop(_ request: UUID) throws { try write(request, to: stopFile) }

    /// Приложение держит микрофон наготове, открывать его не нужно.
    func isStandingBy(now: Date = .now) -> Bool {
        guard let date: Date = read(standbyFile) else { return false }
        return (0..<4).contains(now.timeIntervalSince(date))
    }

    static let startTimeout: TimeInterval = 3
    private struct Start: Codable {
        let request: UUID
        let issuedAt: Date
    }

    func requestStart(_ request: UUID, now: Date = .now) throws {
        try write(Start(request: request, issuedAt: now), to: startFile)
    }

    func requestOff() throws { try write(true, to: offFile) }

    /// Хранится в файле: iOS может перезапустить клавиатуру посреди диктовки.
    var progress: DictationProgress? {
        get { read(insertedFile) }
        nonmutating set {
            if let newValue { try? write(newValue, to: insertedFile) } else { try? FileManager.default.removeItem(at: insertedFile) }
        }
    }

    /// Диктовка закончена: следующая получит новый номер.
    func finish() {
        for file in [requestFile, startFile, stopFile, insertedFile, statusFile] { try? FileManager.default.removeItem(at: file) }
    }

    var forgetWordsRequest: Date? { read(forgetFile) }

    // MARK: Приложение

    /// Свои слова клавиатура хранит у себя, поэтому стирает их сама, когда откроется.
    func forgetWords() throws { try write(Date.now, to: forgetFile) }

    func accepts(_ url: URL) -> UUID? {
        guard url.scheme == "diktovka", url.host() == "record",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value,
              let id = UUID(uuidString: value), id == read(requestFile) else { return nil }
        return id
    }

    func publishStandby() { try? write(Date.now, to: standbyFile) }

    func endStandby() {
        for file in [standbyFile, startFile, offFile] { try? FileManager.default.removeItem(at: file) }
    }

    enum StandbyAction: Equatable { case wait, start(UUID), turnOff }

    /// Запоздавшая команда или таймер ожидания не могут остановить активную запись.
    func standbyAction(isIdle: Bool, until: Date, now: Date = .now) -> StandbyAction? {
        guard isIdle else { return nil }
        if takeOffRequest() || until <= now { return .turnOff }
        if let request = takeStartRequest(now: now) { return .start(request) }
        return .wait
    }

    func takeStartRequest(now: Date = .now) -> UUID? {
        guard let command: Start = read(startFile) else { return nil }
        try? FileManager.default.removeItem(at: startFile)
        guard (0..<Self.startTimeout).contains(now.timeIntervalSince(command.issuedAt)),
              command.request == read(requestFile) else { return nil }
        return command.request
    }

    func takeOffRequest() -> Bool {
        guard FileManager.default.fileExists(atPath: offFile.path()) else { return false }
        try? FileManager.default.removeItem(at: offFile)
        return true
    }

    func isStopRequested(_ request: UUID) -> Bool {
        // После сброса подвисшей диктовки клавиатура уже могла удалить stop.json.
        read(requestFile) != request || read(stopFile) == request
    }

    @discardableResult
    func publish(_ status: Status) -> Bool {
        guard status.request == read(requestFile) else { return false }
        do { try write(status, to: statusFile); return true }
        catch { return false }
    }

    // MARK: Общее

    /// Заброшенные результаты удаляем при следующем обращении к общей папке.
    static let retention: TimeInterval = 15 * 60

    func purgeExpired(now: Date = .now) {
        let last: Status? = read(statusFile)
        if let last {
            guard now.timeIntervalSince(last.updatedAt) >= Self.retention else { return }
            if last.request == read(requestFile) {
                finish()
            } else {
                try? FileManager.default.removeItem(at: statusFile)
                if progress?.request == last.request { progress = nil }
            }
        } else if let date = try? insertedFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(date) >= Self.retention {
            progress = nil
        }
    }

    var status: Status? {
        guard let value: Status = read(statusFile) else { return nil }
        if Date.now.timeIntervalSince(value.updatedAt) >= Self.retention {
            purgeExpired()
            return nil
        }
        return value
    }

    private func read<T: Decodable>(_ file: URL) -> T? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func write(_ value: some Encodable, to file: URL) throws {
        try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
