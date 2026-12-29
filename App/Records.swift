import AVFoundation
import Foundation

/// Запись — это обычные файлы с одним именем: звук `.m4a`, текст `.txt` или оба. Видны и в приложении «Файлы».
nonisolated struct Record: Identifiable, Hashable {
    var name: String
    var date: Date
    var audio: URL?
    var text: URL?
    var id: String { name }
    var files: [URL] { [audio, text].compactMap(\.self) }
}

@Observable
final class Records {
    private(set) var items: [Record] = []
    private let directory: URL

    init(directory: URL = .documentsDirectory.appending(path: "Записи")) {
        self.directory = directory
        reload()
    }

    /// Файлы могли поменять снаружи, поэтому список всегда строится по папке.
    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        var found: [String: Record] = [:]
        for file in files where ["m4a", "txt"].contains(file.pathExtension) {
            let name = file.deletingPathExtension().lastPathComponent
            let date = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            var record = found[name] ?? Record(name: name, date: date)
            record.date = min(record.date, date)
            if file.pathExtension == "m4a" { record.audio = file } else { record.text = file }
            found[name] = record
        }
        items = found.values.sorted { ($0.date, $0.name) > ($1.date, $1.name) }
    }

    /// `name` пустой — запись назовётся по дате.
    func add(name: String = "", date: Date = .now, text: String, audio source: URL? = nil) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Сжимаем во временный файл: в папке не должно появиться недописанное.
        let temp = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: temp) }
        if let source { try await Self.compress(source, to: temp) }
        let name = freeName(name.isEmpty ? Self.title(date) : name)
        if !text.isEmpty { try write(text, to: url(name, "txt"), date: date) }
        if source != nil {
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: temp.path(percentEncoded: false))
            try FileManager.default.moveItem(at: temp, to: url(name, "m4a"))
        }
        reload()
    }

    func text(of record: Record) -> String {
        record.text.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    func setText(_ text: String, of record: Record) throws {
        try write(text, to: url(record.name, "txt"), date: record.date)
        reload()
    }

    /// Возвращает переименованную запись: имя могло занять другую, тогда добавится номер.
    func rename(_ record: Record, to newName: String) throws -> Record {
        let clean = Self.clean(newName)
        guard !clean.isEmpty, clean != record.name else { return record }
        let name = freeName(clean)
        var moved: [(from: URL, to: URL)] = []
        do {
            for file in record.files {
                let target = url(name, file.pathExtension)
                try FileManager.default.moveItem(at: file, to: target)
                moved.append((file, target))
            }
        } catch {
            for (from, to) in moved { try? FileManager.default.moveItem(at: to, to: from) }
            throw error
        }
        reload()
        return items.first { $0.name == name } ?? record
    }

    func delete(_ record: Record) throws {
        defer { reload() }
        for file in record.files { try FileManager.default.removeItem(at: file) }
    }

    private func url(_ name: String, _ ext: String) -> URL { directory.appending(path: "\(name).\(ext)") }

    private func write(_ text: String, to url: URL, date: Date) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
        // Правка создаёт файл заново, а запись должна остаться на своём месте в списке.
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: url.path(percentEncoded: false))
    }

    private func freeName(_ wanted: String) -> String {
        let base = Self.clean(wanted)
        func isFree(_ name: String) -> Bool {
            !["m4a", "txt"].contains { FileManager.default.fileExists(atPath: url(name, $0).path(percentEncoded: false)) }
        }
        if isFree(base) { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first(where: isFree)!
    }

    private static func clean(_ name: String) -> String {
        let text = name.replacing(#/[\/:\\\n]/#, with: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
        return String(text.prefix(80))
    }

    private static func title(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }

    /// AAC 32 кбит/с: для речи хватает, час занимает около 15 МБ.
    @concurrent private nonisolated static func compress(_ source: URL, to target: URL) async throws {
        let reader = try AudioReader(url: source)
        let file = try AVAudioFile(forWriting: target, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioReader.sampleRate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        while let samples = try reader.next() {
            let buffer = AVAudioPCMBuffer(pcmFormat: Recording.format, frameCapacity: AVAudioFrameCount(samples.count))!
            buffer.frameLength = AVAudioFrameCount(samples.count)
            buffer.floatChannelData![0].update(from: samples, count: samples.count)
            try file.write(from: buffer)
        }
        file.close()
    }
}
