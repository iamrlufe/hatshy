import CryptoKit
import Foundation
import Network
import Synchronization

/// Какую модель качать и слушать. 4 и 8 бит почти одинаковы; лёгкая ошибается вдвое чаще, зато идёт на слабых iPhone.
nonisolated enum ModelKind: String, CaseIterable, Identifiable {
    case light, four = "4bit", eight = "8bit" // В этом порядке они стоят в настройках.

    var id: Self { self }
    var title: String {
        switch self {
        case .four: tr("4 бита")
        case .eight: tr("8 бит")
        case .light: tr("«Лёгкая»")
        }
    }
    /// 8 бит с KleidiAI занимают до 1,9 ГБ памяти: на iPhone с 6 ГБ и меньше iOS закроет приложение.
    var isSupported: Bool { self != .eight || ProcessInfo.processInfo.physicalMemory > 7_000_000_000 }

    var summary: String {
        switch self {
        case .light: tr("Самая быстрая. Ошибается чаще, в казахских суммах теряет нули.")
        case .four: tr("Точная, понимает смешанную речь.")
        case .eight: tr("Точность как у 4 бит, памяти нужно вдвое больше.")
        }
    }
    static var recommended: ModelKind { isWeakPhone ? .light : .four }

    /// Телефоны с 4 ГБ памяти и меньше (iPhone XR, 11, 12, 13, SE): модели на 4 бита нужно до 920 МБ, лёгкой — 223 МБ.
    static func isWeak(memory: UInt64) -> Bool { memory < 5_000_000_000 }
    static let isWeakPhone: Bool = {
        #if DEBUG
        // У симулятора память Mac: слабый телефон изображаем аргументом запуска `-weakPhone YES`.
        if UserDefaults.standard.bool(forKey: "weakPhone") { return true }
        #endif
        return isWeak(memory: ProcessInfo.processInfo.physicalMemory)
    }()

    var files: [ModelFile] {
        if self == .light {
            return [ModelFile(kind: self, name: "kk-ky.tzf", size: 42_249_763, sha256: "8cebf29c2f128fbbeed46a93681f47303dc80d0418a723671ba56fe2c2da1f06", packedSize: 37_766_871),
                    ModelFile(kind: self, name: "en-ru-uk.tzf", size: 38_257_705, sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", packedSize: 33_400_935),
                    ModelFile(kind: self, name: "tinylid.bin", size: 4_443_098, sha256: "3c5a84e8ef21c8245f07a9fe1f3ea2c0bf1366b2a2db7ecc26668d491ecf8e79", packedSize: 3_878_012),
                    ModelFile(kind: self, name: "silero_vad.onnx", size: 2_204_103, sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", packedSize: 1_936_861)]
        }
        // Имя кодера у обеих моделей одно, `int8` в нём осталось от 8-битной.
        return [self == .four
            ? ModelFile(kind: self, name: "encoder.int8.onnx", size: 447_808_990,
                        sha256: "5a8b89cf463ebafe9738ae9dbc238f80418ee36b9e47264e67ba8fb0ce634732")
            : ModelFile(kind: self, name: "encoder.int8.onnx", size: 778_007_002,
                        sha256: "585ae4b58d7b6b3a9da7c6752f67202b34cbf404135cfa07df824de23b392b48"),
         ModelFile(kind: self, name: "decoder.onnx", size: 8_442_691,
                   sha256: "b8485b15e2fa8b77b7d025549ca2a800bc7feacf4fb6dcc364ada2aa34e95a83"),
         ModelFile(kind: self, name: "joiner.onnx", size: 6_895_177,
                   sha256: "1f395c76684655825f62a5f0e08d1edb1c6066333b0f64b730958f3b682506fc"),
         ModelFile(kind: self, name: "tokens.txt", size: 40_401,
                   sha256: "0d6873073f5ba056dcd2ecd57654f27ff84c2474c7b399b6d39a9dfecdf533f1")]
    }
    /// Сколько придётся скачать.
    var totalSize: Int64 { files.reduce(0) { $0 + $1.downloadSize } }
    var sizeText: String { totalSize.fileSize }
    var directory: URL { .applicationSupportDirectory.appending(path: self == .four ? "Model" : "Model-\(rawValue)") }
    var isInstalled: Bool { files.allSatisfy(\.isInstalled) }

    static var selected: ModelKind {
        get { UserDefaults.standard.string(forKey: "modelKind").flatMap(Self.init) ?? .four }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "modelKind") }
    }
    /// Папка, из которой распознаёт приложение.
    static var activeDirectory: URL {
        #if DEBUG
        // Замер другой модели: BENCH_MODEL — папка в Documents.
        if let name = ProcessInfo.processInfo.environment["BENCH_MODEL"] { return .documentsDirectory.appending(path: name) }
        #endif
        return selected.directory
    }
}

nonisolated struct ModelFile {
    let kind: ModelKind
    let name: String
    let size: Int64
    /// Сумма того, что скачивается: у лёгкой модели — архива.
    let sha256: String
    /// Размер архива gzip, если файл лежит сжатым.
    var packedSize: Int64?
    var downloadSize: Int64 { packedSize ?? size }

    static let revision = "6cfedca231c21dc475c9aaa9c9fc7f7a4225dbfa"

    /// Отличает загрузки одной модели от другой.
    var id: String { "\(kind.rawValue)/\(name)" }
    static func find(_ id: String?) -> ModelFile? { ModelKind.allCases.flatMap(\.files).first { $0.id == id } }

    var remoteURL: URL {
        if packedSize != nil {
            return URL(string: "https://huggingface.co/iamrlufe/tinyasr-kk-ru-en/resolve/8861b1d97b20b176688589a829a02cd4acd23f2d/\(name).gz")!
        }
        return URL(string: "https://huggingface.co/iamrlufe/GigaAM-Multilingual-v2-sherpa-onnx/resolve/\(Self.revision)/\(id)")!
    }
    var localURL: URL { kind.directory.appending(path: name) }
    var isInstalled: Bool {
        (try? localURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == Int(size)
    }

    /// Проверяет сумму и только потом кладёт файл на место.
    func install(from temp: URL, in directory: URL? = nil) throws {
        guard try Self.sha256(of: temp) == sha256 else { throw ModelError.checksum(name) }
        var dir = directory ?? kind.directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        let destination = dir.appending(path: name)
        // Рабочий файл остаётся на месте до полной проверки и распаковки замены.
        if packedSize != nil {
            let data = try Self.gunzip(Data(contentsOf: temp))
            guard data.count == size else { throw ModelError.checksum(name) }
            try data.write(to: destination, options: .atomic)
        } else {
            guard try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(size) else {
                throw ModelError.checksum(name)
            }
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: destination)
            }
        }
    }

    /// Foundation распаковывает только сам поток deflate, поэтому заголовок gzip пропускаем.
    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data.prefix(1024))
        // Из необязательных полей бывает только имя файла (флаг 8).
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[3] & ~8 == 0 else { throw CocoaError(.fileReadCorruptFile) }
        var start = 10
        if bytes[3] == 8 {
            guard let end = bytes[10...].firstIndex(of: 0) else { throw CocoaError(.fileReadCorruptFile) }
            start = end + 1
        }
        return try (data.dropFirst(start).dropLast(8) as NSData).decompressed(using: .zlib) as Data
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: 4 << 20), !data.isEmpty else { return false }
            hash.update(data: data)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated enum ModelError: LocalizedError {
    case checksum(String), http(Int), space(Int64)

    var errorDescription: String? {
        switch self {
        case .checksum(let name): tr("Файл \(name) скачался с ошибкой. Попробуй ещё раз.")
        case .space(let bytes): tr("Не хватает места: нужно ещё \(bytes.fileSize).")
        case .http(let code): tr("Сервер ответил ошибкой \(code). Попробуй позже.")
        }
    }
}

/// Качает модель фоновой сессией: загрузка идёт и при заблокированном экране.
/// После установки начинает сама, но только по Wi-Fi.
@Observable
final class ModelStore {
    private(set) var selected = ModelKind.selected { didSet { ModelKind.selected = selected } }
    private(set) var installed = Set(ModelKind.allCases.filter(\.isInstalled))
    /// Качаем по одной модели; выбранная до конца загрузки остаётся прежней.
    private(set) var downloading: ModelKind?
    private(set) var error: String?
    private var received: [String: Int64] = [:]
    private var resumeData: [String: Data] = [:]
    private var allowsCellular = false
    private var isNetworkExpensive = false
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private let network = NWPathMonitor()
    // Выбранной остаётся рабочая модель, пока загружается другая.
    @ObservationIgnored private var wanted: ModelKind? {
        get { UserDefaults.standard.string(forKey: "modelDownloadTarget").flatMap(ModelKind.init) }
        set {
            UserDefaults.standard.set(newValue?.rawValue, forKey: "modelDownloadTarget")
            UserDefaults.standard.set(newValue != nil, forKey: "modelWanted")
        }
    }
    @ObservationIgnored private var taskIDs: [String: Int] = [:]
    @ObservationIgnored private var generation = 0
    static let sessionID = "kz.rlufe.diktovka.model"

    var isReady: Bool { installed.contains(selected) }
    var isDownloading: Bool { downloading != nil }
    var isWaitingForWiFi: Bool { isDownloading && isNetworkExpensive && !allowsCellular }

    var progress: Double {
        guard let downloading else { return 0 }
        let done = downloading.files.reduce(Int64(0)) { $0 + ($1.isInstalled ? $1.downloadSize : received[$1.id] ?? 0) }
        return Double(done) / Double(downloading.totalSize)
    }

    init() {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        session = URLSession(configuration: config, delegate: DownloadDelegate(store: self), delegateQueue: nil)
        // Приложение могли закрыть посреди загрузки: подхватываем её.
        Task {
            let pending = await session.allTasks
            guard generation == 0 else { return }
            // Старая версия хранила только флаг и описание задачи.
            if wanted == nil, UserDefaults.standard.bool(forKey: "modelWanted") {
                wanted = pending.lazy.compactMap { ModelFile.find($0.taskDescription)?.kind }.first ?? selected
            }
            var cellular = false
            for task in pending {
                guard let file = ModelFile.find(task.taskDescription), file.kind == wanted, !file.isInstalled else {
                    task.cancel()
                    continue
                }
                taskIDs[file.id] = task.taskIdentifier
                if task.originalRequest?.allowsExpensiveNetworkAccess == true { cellular = true }
            }
            if let target = wanted {
                if target.isInstalled {
                    installed.insert(target)
                    selected = target
                    wanted = nil
                } else {
                    allowsCellular = cellular
                    await download(target, allowsCellular: cellular)
                }
            }
        }
        network.pathUpdateHandler = { [weak self] path in
            let isExpensive = path.isExpensive
            Task { @MainActor in self?.isNetworkExpensive = isExpensive }
        }
        network.start(queue: .main)
    }

    func select(_ kind: ModelKind) {
        if installed.contains(kind) { selected = kind }
    }

    func download(_ kind: ModelKind, allowsCellular: Bool = false) async {
        guard downloading == nil || downloading == kind else { return }
        error = nil
        generation &+= 1
        let attempt = generation
        wanted = kind
        if allowsCellular != self.allowsCellular {
            // Разрешение задаётся вместе с запросом, поэтому начатое приходится начать заново.
            let tasks = await session.allTasks
            guard generation == attempt else { return }
            for task in tasks { task.cancel() }
            taskIDs = [:]
            resumeData = [:]
            received = [:]
            self.allowsCellular = allowsCellular
        }
        let missing = kind.files.filter { !$0.isInstalled }.reduce(Int64(100_000_000)) { $0 + $1.size + ($1.packedSize ?? 0) }
        let free = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, free < missing {
            error = ModelError.space(missing - free).localizedDescription
            if taskIDs.isEmpty { downloading = nil; wanted = nil }
            return
        }
        downloading = kind
        // Пока ничего не стоит, выбор запоминаем сразу: после перезапуска докачаем именно эту модель.
        if installed.isEmpty { selected = kind }
        let pending = await session.allTasks
        guard generation == attempt else { return }
        for task in pending where task.state == .running {
            if let file = ModelFile.find(task.taskDescription), file.kind == kind {
                taskIDs[file.id] = task.taskIdentifier
            }
        }
        for file in kind.files where !file.isInstalled && taskIDs[file.id] == nil {
            let task = resumeData.removeValue(forKey: file.id).map { session.downloadTask(withResumeData: $0) }
                ?? {
                    var request = URLRequest(url: file.remoteURL)
                    request.allowsExpensiveNetworkAccess = allowsCellular
                    return session.downloadTask(with: request)
                }()
            task.taskDescription = file.id
            taskIDs[file.id] = task.taskIdentifier
            task.resume()
        }
        refresh()
    }

    /// Скачанное не пропадает: следующая загрузка продолжит с этого места, пока приложение открыто.
    func stop() async {
        generation &+= 1
        let attempt = generation
        wanted = nil
        taskIDs = [:]
        received = [:]
        for case let task as URLSessionDownloadTask in await session.allTasks {
            guard generation == attempt else { return }
            let data = await task.cancelByProducingResumeData()
            guard generation == attempt else { return }
            if let name = task.taskDescription { resumeData[name] = data }
        }
        refresh()
    }

    /// Если есть другая модель, переходим на неё.
    func delete(_ kind: ModelKind) throws {
        do { try FileManager.default.removeItem(at: kind.directory) } catch CocoaError.fileNoSuchFile {}
        for file in kind.files {
            resumeData[file.id] = nil
            received[file.id] = nil
        }
        installed.remove(kind)
        if wanted == kind { wanted = nil }
        if selected == kind { selected = [.four, .light, .eight].first(where: installed.contains) ?? .four }
    }

    fileprivate func update(_ name: String, taskID: Int, bytes: Int64) {
        guard taskIDs[name] == taskID else { return }
        received[name] = bytes
    }

    fileprivate func finished(_ name: String, taskID: Int, failure: String?, resume: Data?) {
        guard taskIDs[name] == taskID else { return }
        taskIDs[name] = nil
        received[name] = nil
        if let failure { error = failure }
        if let resume { resumeData[name] = resume }
        refresh()
    }

    private func refresh() {
        installed = Set(ModelKind.allCases.filter(\.isInstalled))
        guard let kind = downloading else { return }
        if wanted == kind, installed.contains(kind) {
            selected = kind
            wanted = nil
            downloading = nil
        } else if taskIDs.isEmpty {
            downloading = nil
        }
    }
}

private nonisolated final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private weak let store: ModelStore?
    // Успешный сетевой ответ может завершиться ошибкой при установке файла.
    private let installationErrors = Mutex<[Int: String]>([:])
    init(store: ModelStore) { self.store = store }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite _: Int64) {
        guard let name = downloadTask.taskDescription else { return }
        let taskID = downloadTask.taskIdentifier
        Task { @MainActor [store] in store?.update(name, taskID: taskID, bytes: totalBytesWritten) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let file = ModelFile.find(downloadTask.taskDescription) else { return }
        do {
            let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            guard 200..<300 ~= code else { throw ModelError.http(code) }
            try file.install(from: location)
        } catch {
            let text = error.localizedDescription
            installationErrors.withLock { $0[downloadTask.taskIdentifier] = text }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let name = task.taskDescription else { return }
        // Отменяем только мы сами.
        let taskID = task.taskIdentifier
        let failure = installationErrors.withLock { $0.removeValue(forKey: taskID) }
        let text = (error as? URLError)?.code == .cancelled ? nil : failure ?? error?.localizedDescription
        let resume = (error as? URLError)?.downloadTaskResumeData
        Task { @MainActor [store] in store?.finished(name, taskID: taskID, failure: text, resume: resume) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in DownloadEvents.finish() }
    }
}
