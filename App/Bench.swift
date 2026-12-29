#if DEBUG
import AVFoundation
import UIKit

/// Замер на устройстве: BENCH="4,2" в окружении прогоняет все файлы Documents/bench с 4 и 2 потоками.
enum Bench {
    static func runIfRequested() async {
        // Убрать пробные модели после замера: BENCH_REMOVE="b32,b64" — только папки, где лежит кодер.
        for name in ProcessInfo.processInfo.environment["BENCH_REMOVE"]?.split(separator: ",") ?? [] {
            let folder = URL.documentsDirectory.appending(path: String(name))
            guard FileManager.default.fileExists(atPath: folder.appending(path: "encoder.int8.onnx").path(percentEncoded: false)) else { continue }
            do { try FileManager.default.removeItem(at: folder); log("удалено \(name)") } catch { log("\(name): \(error)") }
        }
        guard let threads = ProcessInfo.processInfo.environment["BENCH"] else { return }
        if threads == "live" { return await live(silently: ProcessInfo.processInfo.environment["BENCH_BACKGROUND"] != nil) }
        // BENCH_REPEAT показывает, останавливается ли рост памяти.
        let repeats = Int(ProcessInfo.processInfo.environment["BENCH_REPEAT"] ?? "") ?? 1
        let dir = URL.documentsDirectory.appending(path: "bench")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            // BENCH_FILES оставляет только файлы, в имени которых есть эта строка.
            .filter { file in ProcessInfo.processInfo.environment["BENCH_FILES"].map(file.lastPathComponent.contains) ?? true }
            .sorted { $0.path() < $1.path() }
        log("старт: доступно \(Memory.availableMB) МБ, занято \(Memory.footprintMB) МБ, файлов \(files.count)")
        for count in threads.split(separator: ",").compactMap({ Int($0) }) {
            let transcriber = Transcriber()
            for file in Array(repeating: files, count: repeats).flatMap({ $0 }) {
                do {
                    var text = ""
                    let stats = try await transcriber.transcribe(file, threads: count) { phrase, _ in text += phrase.text + " " }
                    log("потоков \(count) | \(file.lastPathComponent) | \(stats.summary), пик \(Memory.peakMB) МБ, "
                        + "доступно \(Memory.availableMB) МБ, кусков \(stats.chunks), нагрев \(ProcessInfo.processInfo.thermalState.rawValue)")
                    log("  " + text.prefix(400))
                } catch { log("\(file.lastPathComponent): \(error)") }
            }
            await transcriber.unload()
            log("модель выгружена: занято \(Memory.footprintMB) МБ")
        }
        log("конец")
    }

    /// Подаёт длинную запись со скоростью речи, как с микрофона. Беззвучное воспроизведение держит приложение живым в фоне.
    private static func live(silently: Bool) async {
        var player: AVAudioPlayer?
        let file = URL.documentsDirectory.appending(path: "bench/long_ru.m4a")
        if silently {
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try? AVAudioSession.sharedInstance().setActive(true)
            player = try? AVAudioPlayer(contentsOf: file)
            player?.volume = 0
            player?.play()
        }
        let queue = SampleQueue()
        let feeder = Task.detached {
            let reader = try AudioReader(url: file)
            while let second = try reader.next() {
                for i in stride(from: 0, to: second.count, by: 1600) {
                    queue.append(Array(second[i..<min(i + 1600, second.count)]))
                    try await Task.sleep(for: .milliseconds(100))
                }
            }
            queue.finish()
        }
        let start = Date.now
        let cpu = Memory.cpuTime
        var updates = 0
        let result = try? await Transcriber().live(queue) { stable, full in
            updates += 1
            let time = Date.now.timeIntervalSince(start)
            log(String(format: "%.1f с, обновление %d, в фоне %@, процессор %.0f%%, память %d МБ | %@ | %@", time, updates,
                       UIApplication.shared.applicationState == .background ? "да" : "нет",
                       (Memory.cpuTime - cpu) / time * 100, Memory.footprintMB, String(stable.suffix(30)), String(full.suffix(30))))
        }
        player?.stop()
        _ = await feeder.result
        log("итог: \(result?.stats.summary ?? "ошибка"), пик \(Memory.peakMB) МБ | " + (result?.phrase.text ?? ""))
        log("конец")
    }

    private static func log(_ line: String) { print("BENCH " + line); fflush(stdout) }
}
#endif
