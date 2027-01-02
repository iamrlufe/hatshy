import AVFoundation
import Testing
import UIKit
@testable import Diktovka

struct DiktovkaTests {
    @Test func `stereo 44100 Hz becomes mono 16 kHz`() throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 132_300)!
        buffer.frameLength = 132_300
        for i in 0..<132_300 {
            buffer.floatChannelData![0][i] = 0
            buffer.floatChannelData![1][i] = sin(Float(i) * 0.05) * 0.5  // звук только справа
        }
        do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }

        let reader = try AudioReader(url: url)
        var samples: [Float] = []
        while let chunk = try reader.next() { samples += chunk }
        #expect(abs(samples.count - 48_000) < 200)
        #expect(samples.map(abs).max()! > 0.1)
    }

    @Test func `chunks are cut at pauses and lose nothing`() {
        let samples = (0..<25).map(Float.init)
        var chunker = Chunker(limit: 10)
        var chunks: [[Float]] = []
        for i in samples.indices {
            chunker.append([samples[i]])
            if i == 3 || i == 7 { chunker.addPause(at: i) }
            while let chunk = chunker.next(isFinal: false) { chunks.append(chunk) }
        }
        while let chunk = chunker.next(isFinal: true) { chunks.append(chunk) }
        #expect(chunks.map(\.count) == [7, 10, 8])  // последняя пауза, затем предел, затем остаток
        #expect(chunks.flatMap { $0 } == samples)
    }

    @Test func `live chunks end at a pause after the soft limit`() {
        var chunker = Chunker(limit: 10, softLimit: 4)
        chunker.append((0..<7).map(Float.init))
        chunker.addPause(at: 2)
        #expect(chunker.next(isFinal: false) == nil)
        chunker.addPause(at: 5)
        #expect(chunker.next(isFinal: false) == [0, 1, 2, 3, 4])
        #expect(chunker.next(isFinal: true) == [5, 6])
    }

    @Test func `only words confirmed twice are stable`() {
        var text = StableText()
        #expect(text.update("Завтра в де") == "")
        #expect(text.update("Завтра в девять ут") == "Завтра в")
        #expect(text.update("Завтра в девять утра") == "Завтра в девять")
    }

    @Test func `patch only edits the original text and cursor`() throws {
        let request = UUID(), document = UUID()
        func cursor(_ before: String, after: String = "", otherDocument: Bool = false, otherRequest: Bool = false) -> DictationCursor {
            DictationCursor(request: otherRequest ? UUID() : request, document: otherDocument ? UUID() : document,
                            before: before, after: after, selected: nil, hasText: true)!
        }
        let start = cursor("Привет!")
        let first = try #require(TextPatch(start: start, current: start, inserted: "", target: "Встреча"))
        #expect(first.delete == 0 && first.insert == " Встреча")
        let grow = try #require(TextPatch(start: start, current: cursor("Привет! Встреча"), inserted: "Встреча", target: "Встреча в 9"))
        #expect(grow.delete == 0 && grow.insert == " в 9")
        let typed = "Привет! Встреча в девять"
        func patch(_ current: DictationCursor) -> TextPatch? {
            TextPatch(start: start, current: current, inserted: "Встреча в девять", target: "Встреча в 9 утра")
        }
        let fix = try #require(patch(cursor(typed)))
        #expect(fix.delete == 6 && fix.insert == "9 утра")
        #expect(patch(cursor("Мне девять")) == nil)
        #expect(patch(cursor(typed + ", ок")) == nil)
        #expect(patch(cursor(typed, after: " дальше")) == nil)
        #expect(patch(cursor(typed, otherDocument: true)) == nil)
        #expect(patch(cursor(typed, otherRequest: true)) == nil)
        // Новый идентификатор требует ручного подтверждения, даже когда текст совпадает.
        #expect(TextPatch(start: start, current: cursor("Привет!", otherDocument: true), inserted: "", target: "Текст") == nil)
        #expect(TextPatch(start: start, current: cursor("Мама", otherDocument: true), inserted: "", target: "Текст") == nil)
    }

    @Test func `patch works when the chat shows only the end of a long text`() throws {
        let request = UUID(), document = UUID()
        func cursor(_ before: String) -> DictationCursor {
            DictationCursor(request: request, document: document, before: before, after: nil, selected: nil, hasText: true)!
        }
        func patch(_ before: String) -> TextPatch? {
            TextPatch(start: cursor("Привет!"), current: cursor(before), inserted: "Как дела? Буду в девять", target: "Как дела? Буду в 9")
        }
        #expect(patch("Буду в девять") == patch("Привет! Как дела? Буду в девять"))
        #expect(patch(" Буду в девять")?.delete == 6)
        #expect(patch("уду в девять") == nil)
        #expect(patch("девять")?.insert == "9")
        #expect(patch("") == nil)
    }

    @Test func `restarted keyboard continues only where it stopped`() throws {
        let saved = DictationProgress(request: UUID(), document: UUID(), text: "Встреча в")
        func cursor(_ before: String, document: UUID? = nil) -> DictationCursor {
            DictationCursor(request: saved.request, document: document ?? saved.document, before: before, after: nil, selected: nil, hasText: true)!
        }
        let current = cursor("Привет! Встреча в")
        let start = try #require(DictationCursor(resuming: saved, at: current))
        #expect(TextPatch(start: start, current: current, inserted: saved.text, target: "Встреча в 9")?.insert == " 9")
        #expect(DictationCursor(resuming: saved, at: cursor("Привет!")) == nil)
        #expect(DictationCursor(resuming: saved, at: cursor("Встреча в", document: UUID())) == nil)
        #expect(DictationCursor(resuming: saved, at: cursor("НеВстреча в")) == nil)
        let empty = DictationProgress(request: saved.request, document: saved.document)
        #expect(DictationCursor(resuming: empty, at: cursor("Привет!", document: UUID())) == nil)
        #expect(DictationCursor(resuming: empty, at: cursor("Привет!")) == nil)
        #expect(DictationCursor(resuming: empty, at: cursor("Мама", document: UUID())) == nil)
    }

    @Test(arguments: [
        ("Привет! Встреча в девять, ок", "Встреча в девять", "Встреча в девять утра у офиса", "утра у офиса"),
        ("Встреча в девять", "Встреча в девять", "Встреча в девять", ""),
        ("Встреча в девять", "Встреча в девять", "Встреча в 9 утра", "Встреча в 9 утра"),
        ("", "Встреча в девять", "Встреча в девять утра", "Встреча в девять утра"),
        ("Дана пришла", "Да", "Да, конечно", "Да, конечно"),
        ("Привет", "", "Встреча", "Встреча"),
    ]) func `button inserts only what is missing`(field: String, inserted: String, target: String, rest: String) {
        let progress = DictationProgress(request: UUID(), document: UUID(), text: inserted)
        #expect(progress.rest(of: target, in: field, document: progress.document, hasText: !field.isEmpty) == rest)
        #expect(progress.rest(of: target, in: field, document: UUID(), hasText: !field.isEmpty) == target)
    }

    @Test func `button offers full text when the previous insertion cannot be verified`() {
        let progress = DictationProgress(request: UUID(), document: UUID(), text: "Встреча")
        func rest(_ field: String, _ document: UUID, hasText: Bool = true) -> String {
            progress.rest(of: "Встреча в девять", in: field, document: document, hasText: hasText)
        }
        #expect(rest("Завтра в 9 утра встречаемся.", progress.document) == "Встреча в девять")
        #expect(rest("", progress.document, hasText: false) == "Встреча в девять")
        #expect(rest("Другой чат", UUID()) == "Встреча в девять")
    }

    @Test func `inserted text survives a keyboard restart and is cleared at the end`() throws {
        let handoff = Handoff(directory: .temporaryDirectory.appending(path: UUID().uuidString))
        try FileManager.default.createDirectory(at: handoff.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: handoff.directory) }
        let progress = DictationProgress(request: UUID(), document: UUID(), text: "Раз")
        handoff.progress = progress
        #expect(Handoff(directory: handoff.directory).progress == progress)
        handoff.finish()
        #expect(handoff.progress == nil)
    }

    @Test func `unknown context or a selection requires manual insertion`() {
        let request = UUID(), document = UUID()
        #expect(DictationCursor(request: request, document: document, before: nil, after: nil, selected: nil, hasText: true) == nil)
        #expect(DictationCursor(request: request, document: document, before: "", after: nil, selected: "Да", hasText: true) == nil)
        #expect(DictationCursor(request: request, document: document, before: nil, after: nil, selected: nil, hasText: false) != nil)
    }

    @Test func `import never removes a picked file or an external Inbox`() throws {
        let docs = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: docs.appending(path: "Inbox"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: docs) }
        let copy = docs.appending(path: "Inbox/voice.m4a")
        try Data([1]).write(to: copy)
        #expect(AudioSource.openURL.canRemove(copy, documents: docs))
        #expect(!AudioSource.picker.canRemove(copy, documents: docs))
        #expect(!AudioSource.openURL.canRemove(docs.appending(path: "Личное/Inbox/voice.m4a"), documents: docs))
        #expect(!AudioSource.openURL.canRemove(docs.appending(path: "Inbox/../voice.m4a"), documents: docs))
        #expect(!AudioSource.recovery.canRemove(docs.appending(path: "voice.caf")))
        #expect(AudioSource.recovery.canRemove(AudioSource.recordings.appending(path: "123.caf")))
    }

    @Test func `standby expiry and off never interrupt a recording`() throws {
        let handoff = Handoff(directory: .temporaryDirectory.appending(path: UUID().uuidString))
        try FileManager.default.createDirectory(at: handoff.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: handoff.directory) }
        let now = Date.now
        #expect(handoff.standbyAction(isIdle: false, until: now - 1, now: now) == nil)
        #expect(handoff.standbyAction(isIdle: true, until: now - 1, now: now) == .turnOff)
        try handoff.requestOff()
        #expect(handoff.standbyAction(isIdle: false, until: now + 60, now: now) == nil)
        handoff.endStandby()
        #expect(handoff.standbyAction(isIdle: true, until: now + 60, now: now) == .wait)
        let request = try handoff.currentRequest()
        try handoff.requestStart(request, now: now)
        #expect(handoff.standbyAction(isIdle: true, until: now + 60, now: now) == .start(request))
    }

    @Test func differentDocumentsNeverReceivePatches() throws {
        let request = UUID()
        func cursor(_ before: String) throws -> DictationCursor {
            try #require(DictationCursor(request: request, document: UUID(), before: before, after: nil,
                                         selected: nil, hasText: !before.isEmpty))
        }
        let a = try cursor(""), b = try cursor(""), c = try cursor("девять")
        #expect(TextPatch(start: a, current: b, inserted: "", target: "Текст") == nil)
        #expect(TextPatch(start: a, current: c, inserted: "Буду в девять", target: "Буду в 9") == nil)
        #expect(TextPatch(start: a, current: a, inserted: "", target: "Текст")?.insert == "Текст")
    }

    @Test func rewrittenFieldKeepsFinalDictationAvailable() {
        let p = DictationProgress(request: UUID(), document: UUID(), text: "Встреча")
        #expect(p.rest(of: "Встреча", in: "Привет", document: p.document, hasText: true) == "Встреча")
        #expect(p.rest(of: "Встреча", in: "Встреча", document: UUID(), hasText: true) == "Встреча")
    }

    @Test func delayedStartExpiresWithTheKeyboardTimeout() throws {
        let h = Handoff(directory: .temporaryDirectory.appending(path: UUID().uuidString))
        try FileManager.default.createDirectory(at: h.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let id = try h.currentRequest(), now = Date(timeIntervalSince1970: 1_800_000_000)
        for delay in [-60.0, 3, 30] {
            try h.requestStart(id, now: now)
            #expect(h.standbyAction(isIdle: true, until: now + 60, now: now + delay) == .wait)
            #expect(h.takeStartRequest(now: now) == nil)
        }
        try h.requestStart(id, now: now)
        #expect(h.takeStartRequest(now: now + 2) == id)
        let future = Handoff.Status(request: id, phase: .done, startedAt: now, updatedAt: now + 60)
        #expect(!future.canAutoInsert(now: now))
    }

    @Test func clearingStalledRequestPreservesStopIntent() throws {
        let h = Handoff(directory: .temporaryDirectory.appending(path: UUID().uuidString))
        try FileManager.default.createDirectory(at: h.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let id = try h.currentRequest()
        try h.requestStop(id)
        h.finish()
        #expect(h.isStopRequested(id))
        let next = try h.currentRequest()
        #expect(h.isStopRequested(id))
        #expect(!h.isStopRequested(next))
    }

    @Test func lightModelKeepsTimestampsAfterRemovingEllipsis() {
        let phrase = LightRecognizer.phrase(from: [.init(text: "Мен", start: 0), .init(text: "келемін...", start: 1)])
        #expect(phrase.text == "Мен келемін")
        #expect(phrase.words == [TimedWord(text: "Мен", start: 0), TimedWord(text: "келемін", start: 1)])
    }

    @Test func `failed decoder stops buffering microphone samples`() throws {
        let queue = SampleQueue()
        queue.append([1, 2])
        queue.discard()
        queue.append([3])
        let remaining = try queue.drain()
        #expect(remaining.isFinished && remaining.samples.isEmpty)
    }

    @Test func sampleOverflowSignalsFailureInsteadOfDroppingSpeech() throws {
        let queue = SampleQueue(capacity: 3)
        queue.append([1, 2])
        queue.append([3, 4])
        #expect(throws: CocoaError.self) { _ = try queue.drain() }
        queue.discard()
        #expect(try queue.drain().isFinished)
    }

    @Test func diskFullKeepsTheAudioPrefixAndLiveSamples() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = try Recording(url: url) { file, buffer in
            guard file.framePosition == 0 else { throw CocoaError(.fileWriteOutOfSpace) }
            try file.write(from: buffer)
        }
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: Recording.format, frameCapacity: 128))
        buffer.frameLength = 128
        buffer.floatChannelData![0].update(repeating: 0.25, count: 128)
        recording.write(buffer)
        recording.write(buffer)
        recording.finish()
        await recording.waitForFile()
        #expect(recording.failure == .writing)
        #expect(recording.savedFrames == 128)
        #expect(try AVAudioFile(forReading: url).length == 128)
        let chunk = try recording.samples.drain()
        #expect(chunk.samples.count == 256 && chunk.isFinished)
    }

    @Test func firstRecordingErrorSurvivesShutdown() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = try Recording(url: url)
        recording.fail(.conversion)
        recording.fail(.writing)
        recording.finish()
        await recording.waitForFile()
        #expect(recording.failure == .conversion)
        #expect(try recording.samples.drain().isFinished)
    }

    @Test func `missing voice detector throws instead of terminating`() {
        #expect(throws: (any Error).self) { _ = try Transcriber.makeVAD(modelPath: nil) }
    }

    @Test func `app accepts only the link its keyboard issued`() throws {
        let handoff = Handoff(directory: .temporaryDirectory.appending(path: "\(UUID())"))
        try FileManager.default.createDirectory(at: handoff.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: handoff.directory) }
        #expect(handoff.accepts(Handoff.url(for: UUID())) == nil)

        let request = try handoff.currentRequest()
        #expect(try handoff.currentRequest() == request)
        #expect(handoff.accepts(Handoff.url(for: request)) == request)
        #expect(handoff.accepts(Handoff.url(for: UUID())) == nil)

        #expect(!handoff.isStopRequested(request))
        try handoff.requestStop(request)
        #expect(handoff.isStopRequested(request))

        try handoff.requestStart(UUID())
        #expect(handoff.takeStartRequest() == nil)
        try handoff.requestStart(request)
        #expect(handoff.takeStartRequest() == request)
        #expect(handoff.takeStartRequest() == nil)

        #expect(!handoff.isStandingBy())
        handoff.publishStandby()
        #expect(handoff.isStandingBy() && !handoff.isStandingBy(now: .now + 10))
        try handoff.requestOff()
        #expect(handoff.takeOffRequest() && !handoff.takeOffRequest())
        handoff.endStandby()
        #expect(!handoff.isStandingBy())

        handoff.finish()
        #expect(handoff.accepts(Handoff.url(for: request)) == nil)
    }

    @Test func `old text is not inserted and a dead app is noticed`() {
        let now = Date.now
        var status = Handoff.Status(request: UUID(), phase: .done, startedAt: now, updatedAt: now.addingTimeInterval(-10))
        #expect(status.canAutoInsert(now: now) && !status.isStalled(now: now))
        status.updatedAt = now.addingTimeInterval(-90)
        #expect(!status.canAutoInsert(now: now))
        status.phase = .recording
        #expect(status.isStalled(now: now))
    }

    @Test func expiredDictationIsRemovedAndLateResultsAreRejected() throws {
        let h = Handoff(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
        try FileManager.default.createDirectory(at: h.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let id = try h.currentRequest(), now = Date.now
        h.progress = DictationProgress(request: id, document: UUID(), text: "Черновик")
        let result = Handoff.Status(request: id, phase: .done, startedAt: now, updatedAt: now, text: "Итог")
        #expect(h.publish(result))
        h.purgeExpired(now: now + 90)
        #expect(h.status?.text == "Итог")
        h.purgeExpired(now: now + Handoff.retention)
        #expect(h.status == nil && h.progress == nil)
        let next = try h.currentRequest()
        #expect(next != id)
        #expect(!h.publish(result))
        #expect(h.status == nil)
    }

    @Test func `models do not mix`() {
        let files = ModelKind.allCases.flatMap(\.files)
        #expect(Set(files.map(\.localURL)).count == files.count)
        #expect(Set(files.map(\.remoteURL)).count == files.count)
        #expect(files.allSatisfy { ModelFile.find($0.id)?.localURL == $0.localURL })
        #expect(ModelFile.find("encoder.int8.onnx") == nil)
    }

    @Test func `light model goes first and is offered only to weak phones`() {
        #expect(ModelKind.allCases == [.light, .four, .eight])
        #expect(ModelKind.isWeak(memory: 3_900_000_000) && !ModelKind.isWeak(memory: 5_900_000_000))
    }

    @Test func `packed model file is unpacked`() throws {
        // printf 'сәлем' | gzip, с именем файла в заголовке и без.
        let plain = try #require(Data(base64Encoded: "H4sIAAAAAAAA/7vYeHnmhd0Xtl7YAwDtQLIDCgAAAA=="))
        let named = try #require(Data(base64Encoded: "H4sICAAAAAAA/3NhbGVtLnR4dAC72Hh55oXdF7Ze2AMA7UCyAwoAAAA="))
        #expect(try ModelFile.gunzip(plain) == Data("сәлем".utf8))
        #expect(try ModelFile.gunzip(named) == Data("сәлем".utf8))
        #expect(throws: (any Error).self) { try ModelFile.gunzip(Data("<html>404</html> not a gzip".utf8)) }
    }

    @Test func failedModelUpdateKeepsInstalledVersion() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appending(path: "tokens.txt"), incoming = dir.appending(path: "download")
        try Data("old".utf8).write(to: target)
        let data = try #require(Data(base64Encoded: "H4sIAAAAAAAA/7vYeHnmhd0Xtl7YAwDtQLIDCgAAAA=="))
        try data.write(to: incoming)
        let checksum = try ModelFile.sha256(of: incoming)
        func install(expected: Int64) throws {
            let file = ModelFile(kind: .light, name: "tokens.txt", size: expected, sha256: checksum, packedSize: Int64(data.count))
            try file.install(from: incoming, in: dir)
        }
        #expect(throws: ModelError.self) { try install(expected: 123) }
        #expect(try String(contentsOf: target, encoding: .utf8) == "old")
        try install(expected: Int64("сәлем".utf8.count))
        #expect(try String(contentsOf: target, encoding: .utf8) == "сәлем")
    }

    @Test func `related languages count as Kazakh and the previous one is preferred`() {
        #expect(SpeechLanguage.likeliest(["uz": 0.3, "tt": 0.2, "ru": 0.4], previous: nil) == .kk)
        #expect(SpeechLanguage.likeliest(["uk": 0.5, "kk": 0.3], previous: nil) == .ru)
        #expect(SpeechLanguage.likeliest(["en": 0.5, "ru": 0.3], previous: .ru) == .ru)
        #expect(SpeechLanguage.likeliest(["en": 0.95, "ru": 0.05], previous: .ru) == .en)
        #expect(LightRecognizer.clean("Рахмет,  сау бол...") == "Рахмет, сау бол")
    }

    @Test func `damaged model file is rejected`() throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        #expect(try ModelFile.sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(throws: ModelError.self) { try ModelKind.four.files[3].install(from: url) }
    }
}

struct SuggesterTests {
    private final class Token {}
    private let index: WordIndex

    init() throws {
        index = try #require(Bundle(for: Token.self).url(forResource: "words", withExtension: "bin").flatMap(WordIndex.init))
    }

    @Test(arguments: [("рахм", "рахмет"), ("кешиксениз", "кешіксеңіз"), ("калайсын", "қалайсың"), ("жок", "жоқ"),
                      ("привт", "привет"), ("Жумыс", "Жұмыс"), ("телефн", "телефон"), ("БУГИН", "БҮГІН")])
    func correction(typed: String, expected: String) {
        #expect(Suggester(index: index).suggestions(before: "сөз " + typed).contains(.word(expected)))
    }

    @Test func unknownWordIsOfferedAsTyped() {
        #expect(Suggester(index: index).suggestions(before: "кешиксениз").first == .typed("кешиксениз"))
        #expect(!Suggester(index: index).suggestions(before: "қалай").contains(.typed("қалай")))
    }

    @Test func wordUnderCursorIncludesTail() {
        #expect(Suggester(index: index).suggestions(before: "мен кешикс", after: "ениз, деп").contains(.word("кешіксеңіз")))
    }

    @Test func learnsAfterThreeTimesOrChoice() {
        let suggester = Suggester(index: index)
        suggester.learn("Хатшыбек"); suggester.learn("хатшыбек")
        #expect(!suggester.suggestions(before: "хатшыб").contains(.word("хатшыбек")))
        suggester.learn("хатшыбек")
        #expect(suggester.suggestions(before: "хатшыб").contains(.word("хатшыбек")))
        suggester.forget()
        #expect(!suggester.suggestions(before: "хатшыб").contains(.word("хатшыбек")))
        suggester.learn("пароль123")
        #expect(suggester.memory == .init())
    }

    @Test func capitalizedNamesAreNotReplacedByDifferentWords() {
        let suggester = Suggester(index: index)
        for name in ["Ерлан", "Талғат"] {
            #expect(suggester.correction(before: name) == nil)
            #expect(suggester.correction(before: "Сәлем! " + name) == nil)
        }
    }

    @Test func keepAmbiguousKazakhWordsForManualSelection() {
        let suggester = Suggester(index: index)
        for word in ["ханшасы", "жиырма ханшасы", "қазнұу", "мен қазнұу"] {
            #expect(suggester.correction(before: word) == nil)
        }
    }

    @Test func keyboardExceptionsAreBoundedAndDoNotStoreInvalidInput() {
        let suggester = Suggester(index: index)
        suggester.keep("пароль123")
        #expect(suggester.memory.kept.isEmpty)
        for i in 0..<3100 {
            var word = "сөз", n = i
            repeat {
                word.append(Character(Unicode.Scalar(1072 + n % 32)!))
                n /= 32
            } while n > 0
            suggester.keep(word)
        }
        #expect(suggester.memory.kept.count <= 3000)
        suggester.forget()
        #expect(suggester.memory == .init())
    }

    @Test func brokenDictionaryIsRejected() throws {
        let url = URL.temporaryDirectory.appending(path: "broken.bin")
        try Data("HKW1\u{1}\0\0\0\u{1}\0\0\0".utf8).write(to: url)
        #expect(WordIndex(url: url) == nil)
    }
}

struct FieldModeTests {
    private func mode(_ keyboard: UIKeyboardType = .default, returnKey: UIReturnKeyType = .default, autocorrection: UITextAutocorrectionType = .default,
                      isSecure: Bool = false, contentType: UITextContentType? = nil) -> FieldMode {
        FieldMode(keyboardType: keyboard, returnKey: returnKey, autocorrection: autocorrection, isSecure: isSecure, contentType: contentType)
    }

    @Test func searchSuggestsButDoesNotCorrect() {
        #expect(mode(.webSearch) == .suggestionsOnly)
        #expect(mode(returnKey: .search) == .suggestionsOnly)
        #expect(mode(.webSearch, autocorrection: .no) == .suggestionsOnly)
        #expect(mode(returnKey: .search, autocorrection: .no) == .suggestionsOnly)
    }

    @Test func addressesPasswordsAndCodesStayOff() {
        #expect(mode(.URL, returnKey: .go) == .off)
        #expect(mode(.emailAddress, returnKey: .search) == .off)
        #expect(mode(returnKey: .search, isSecure: true) == .off)
        #expect(mode(.webSearch, contentType: .password) == .off)
        #expect(mode(contentType: .oneTimeCode) == .off)
        // Просто «не исправлять» (логин, код): подсказок нет, поиском это поле не назвать.
        #expect(mode(autocorrection: .no) == .off)
        #expect(mode(returnKey: .go, autocorrection: .no) == .off)
    }

    @Test func ordinaryTextIsFull() {
        #expect(mode() == .full)
        #expect(mode(returnKey: .send) == .full)
        #expect(mode(autocorrection: .yes) == .full)
    }
}

struct KeyPickerTests {
    // Две клавиши рядом и пробел под ними.
    private let picker = KeyPicker(targets: [.init(frame: CGRect(x: 0, y: 0, width: 36, height: 52), letter: "к"),
                                             .init(frame: CGRect(x: 36, y: 0, width: 36, height: 52), letter: "е"),
                                             .init(frame: CGRect(x: 0, y: 52, width: 72, height: 52), letter: nil)])

    @Test func likelyLetterWinsOnlyNearBorder() {
        let likely: [Character: Double] = ["к": 0.9, "е": 0.01]
        #expect(picker.pick(CGPoint(x: 39, y: 26), likely: likely) == 0)
        #expect(picker.pick(CGPoint(x: 54, y: 26), likely: likely) == 1)
        #expect(picker.pick(CGPoint(x: 39, y: 26), likely: [:]) == 1)
        #expect(picker.pick(CGPoint(x: 10, y: 54), likely: likely) == 2)
    }

    @Test func fingerLandsLowSoLettersAreLifted() {
        // Две буквы одна над другой и пробел внизу.
        let rows = KeyPicker(targets: [.init(frame: CGRect(x: 0, y: 0, width: 36, height: 52), letter: "к"),
                                       .init(frame: CGRect(x: 0, y: 52, width: 36, height: 52), letter: "а"),
                                       .init(frame: CGRect(x: 0, y: 104, width: 36, height: 52), letter: nil)])
        #expect(rows.pick(CGPoint(x: 18, y: 54), likely: [:]) == 0)  // чуть ниже границы: хотели верхнюю
        #expect(rows.pick(CGPoint(x: 18, y: 56), likely: [:]) == 1)
        #expect(rows.pick(CGPoint(x: 18, y: 105), likely: [:]) == 2)  // служебные клавиши не сдвигаются
        #expect(rows.pick(CGPoint(x: 18, y: 1), likely: [:]) == 0)  // у верхнего края остаётся своя клавиша
    }

    @Test func smallSlideKeepsKey() {
        #expect(!picker.hasLeft(0, CGPoint(x: 45, y: 26)))
        #expect(picker.hasLeft(0, CGPoint(x: 54, y: 26)))
    }
}

extension SuggesterTests {
    @Test(arguments: [("калай", "қалай"), ("Калай", "Қалай"), ("жок", "жоқ"), ("жаксы", "жақсы"), ("толган", "толған"), ("привт", "привет")])
    func autocorrects(typed: String, expected: String) {
        #expect(Suggester(index: index).correction(before: typed) == expected)
    }

    @Test(arguments: ["қалай", "мен", "бала", "магазин", "хорошо", "сіз Калай", "ЖОК", "құжаттарың", "айтшы", "к", "телеграм", "мен телеграм"])
    func leavesAlone(text: String) {
        #expect(Suggester(index: index).correction(before: text) == nil)
    }

    /// Клавиша выше или ниже нужной: «р» и «н», «ж» и «з» стоят друг над другом.
    @Test(arguments: [("бінге", "бірге"), ("қазет", "қажет")])
    func fixesTypoOnKeyAboveOrBelow(typed: String, expected: String) {
        #expect(Suggester(index: index).correction(before: typed) == expected)
    }

    /// Без контекста кандидатов несколько и уверенности нет; слово, которое идёт после предыдущего, перевешивает.
    @Test func previousWordBreaksTie() {
        #expect(Suggester(index: index).correction(before: "жаым") == nil)
        #expect(Suggester(index: index).correction(before: "бір жаым") == "жарым")
        // Знак препинания обрывает связь слов.
        #expect(Suggester(index: index).correction(before: "бір, жаым") == nil)
        // Предыдущее слово не заставляет менять верное.
        #expect(Suggester(index: index).correction(before: "бір жарым") == nil)
    }

    @Test func keptWordIsNotCorrectedAgain() {
        let suggester = Suggester(index: index)
        suggester.keep("калай")
        #expect(suggester.correction(before: "калай") == nil)
        suggester.forget()
        #expect(suggester.correction(before: "калай") == "қалай")
    }

    @Test func russianContextKeepsRussianWord() {
        let suggester = Suggester(index: index)
        #expect(suggester.correction(before: "коп") == "көп")
        suggester.learn("сегодня")
        #expect(suggester.correction(before: "коп") == nil)
    }
}

@MainActor
struct RecordsTests {
    @Test func `feed title is the given name or the beginning of the text`() {
        let dictated = Record(name: "2026-12-29 17.50 2", date: .now)
        #expect(dictated.title(text: "Привет. Это проверка") == "Привет")
        #expect(dictated.title(text: "Ертең бара аласың ба? Хабарла") == "Ертең бара аласың ба?")
        #expect(dictated.title(text: "завтра в девять утра встречаемся у офиса возьми договор") == "завтра в девять утра…")
        #expect(dictated.preview(text: "Привет. Это проверка") == "Это проверка")
        #expect(dictated.preview(text: "завтра в девять утра встречаемся у офиса возьми договор") == "встречаемся у офиса возьми договор")
        #expect(dictated.title(text: " ") == "Без текста")
        #expect(Record(name: "Встреча", date: .now).title(text: "Привет.") == "Встреча")
    }

    @Test func `feed is grouped by day and searched by text`() async throws {
        let directory = URL.temporaryDirectory.appending(path: "\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let records = Records(directory: directory)
        let today = Calendar.current.startOfDay(for: .now) + 3600
        try await records.add(date: today, text: "Сегодня договор")
        try await records.add(date: today + 60, text: "Бүгін кездесеміз")
        try await records.add(date: today - 86400, text: "Вчера ДОГОВОР")
        #expect(await records.days(matching: "").map(\.records.count) == [2, 1])
        #expect(await records.days(matching: " договор ").map(\.records.count) == [1, 1])
        #expect(await records.days(matching: "самолёт").isEmpty)
    }

    private let directory = URL.temporaryDirectory.appending(path: "записи \(UUID())")

    /// Секунды тона в том же виде, в каком пишет микрофон.
    private func tone(seconds: Int) async throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).caf")
        let recording = try Recording(url: url)
        for second in 0..<seconds {
            let buffer = AVAudioPCMBuffer(pcmFormat: Recording.format, frameCapacity: 16_000)!
            buffer.frameLength = 16_000
            for i in 0..<16_000 { buffer.floatChannelData![0][i] = 0.3 * sin(Float(second * 16_000 + i) * 0.17) }
            recording.write(buffer)
        }
        recording.finish()
        await recording.waitForFile()
        return url
    }

    @Test func archiveFiltersCombineWithSearchAndKeepAudioOnlyRecords() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["Сұхбат.m4a", "Жоба.m4a", "Жоба.txt", "Жоспар.txt"] {
            try Data("Кездесу".utf8).write(to: directory.appending(path: name))
        }
        let records = Records(directory: directory)
        let audio = await records.days(matching: "", filter: .withAudio).flatMap(\.records)
        #expect(Set(audio.map(\.name)) == ["Сұхбат", "Жоба"])
        let text = await records.days(matching: "кездесу", filter: .textOnly).flatMap(\.records)
        #expect(text.map(\.name) == ["Жоспар"])
        let mixed = await records.days(matching: "кездесу", filter: .withAudio).flatMap(\.records)
        #expect(mixed.map(\.name) == ["Жоба"])
        #expect(await records.days(matching: "Сұхбат", filter: .textOnly).isEmpty)
    }

    @Test func dotsOnlyNameGetsVisibleDate() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let records = Records(directory: directory)
        let item = try #require(try await records.add(name: "...", text: "Сәлем"))
        #expect(item.isAutoNamed && records.text(of: item) == "Сәлем")
    }

    @Test func newRecordingDoesNotInheritOldTiming() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let records = Records(directory: directory)
        let stale = directory.appending(path: ".Встреча.words")
        try JSONEncoder().encode([TimedWord(text: "Встреча", start: 15)]).write(to: stale)
        let item = try #require(try await records.add(name: "Встреча", text: "Встреча сегодня"))
        #expect(records.timing(of: item).isEmpty)
        #expect(FileManager.default.fileExists(atPath: stale.path))
    }

    @Test func failedUndoRollsBackAudioAndCanBeRetried() async throws {
        let fm = FileManager.default, records = Records(directory: directory)
        defer { records.purge(); try? fm.removeItem(at: directory) }
        let source = try await tone(seconds: 1)
        defer { try? fm.removeItem(at: source) }
        let item = try #require(try await records.add(name: "Пара", text: "Текст", audio: source))
        try records.delete(item)
        let trash = URL.temporaryDirectory.appending(path: "Удалённые " + directory.lastPathComponent)
        let file = trash.appending(path: "Пара.txt"), hold = trash.appending(path: "hold")
        try fm.moveItem(at: file, to: hold)
        #expect(throws: (any Error).self) { try records.undoDelete() }
        #expect(records.items.isEmpty)
        #expect(fm.fileExists(atPath: trash.appending(path: "Пара.m4a").path))
        try fm.moveItem(at: hold, to: file)
        try records.undoDelete()
        #expect(records.items.first?.files.count == 2)
        #expect(records.text(of: item) == "Текст")
    }

    @Test func savesSoundAndText() async throws {
        let records = Records(directory: directory)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await records.add(date: date, text: "Сәлем, әлем", audio: tone(seconds: 5))
        let record = try #require(records.items.first)
        #expect(records.text(of: record) == "Сәлем, әлем")
        #expect(abs(record.date.timeIntervalSince(date)) < 1)
        let audio = try AVAudioFile(forReading: #require(record.audio))
        #expect(abs(Double(audio.length) / audio.processingFormat.sampleRate - 5) < 0.3)
        let size = try #require(record.audio?.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size < 60_000)
    }

    @Test func sameNameDoesNotOverwrite() async throws {
        let records = Records(directory: directory)
        try await records.add(name: "Голосовое", text: "первое")
        try await records.add(name: "Голосовое", text: "второе")
        #expect(Set(records.items.map(\.name)) == ["Голосовое", "Голосовое 2"])
        #expect(Set(records.items.map(records.text)) == ["первое", "второе"])
    }

    @Test func editRenameDelete() async throws {
        let records = Records(directory: directory)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await records.add(date: date, text: "было", audio: tone(seconds: 1))
        _ = try records.setText("стало", of: records.items[0], replacing: "было")
        #expect(abs(records.items[0].date.timeIntervalSince(date)) < 1)
        let renamed = try records.rename(records.items[0], to: " Встреча 10:30/офис ")
        #expect(renamed.name == "Встреча 10-30-офис")
        #expect(renamed.files.count == 2)
        #expect(records.text(of: renamed) == "стало")
        #expect(try records.rename(renamed, to: "  ") == renamed)
        try records.delete(renamed)
        #expect(records.items.isEmpty)
        try records.undoDelete()
        #expect(records.items.first?.name == renamed.name)
        #expect(records.items.first?.files.count == 2)
        try records.delete(records.items[0])
        records.purge()
        try records.undoDelete()
        #expect(records.items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).isEmpty)
    }

    @Test func `word times survive renaming and undo`() async throws {
        let records = Records(directory: directory)
        let timing = [TimedWord(text: "Сәлем", start: 0.4)]
        let added = try #require(try await records.add(text: "Сәлем", audio: tone(seconds: 1), timing: timing))
        let renamed = try records.rename(added, to: "Привет")
        #expect(records.timing(of: renamed) == timing)
        try records.delete(renamed)
        #expect(records.timing(of: renamed).isEmpty)
        try records.undoDelete()
        #expect(records.timing(of: renamed) == timing)
    }

    @Test func `search shows and marks the place it found`() async throws {
        let records = Records(directory: directory)
        let text = "Завтра в девять утра встречаемся у нового офиса, возьми с собой Договор и ключи"
        let record = try #require(try await records.add(text: text))
        let preview = records.preview(of: record, matching: " договор")
        #expect(preview == "…нового офиса, возьми с собой Договор и ключи")
        #expect(preview.matches(of: "договор").map { String(preview[$0]) } == ["Договор"])
        #expect("Қала қаласы".matches(of: "қала").count == 2)
        #expect(String("Мен қалада".highlighted("қала").characters) == "Мен қалада")
    }

    @Test func externalChangesKeepBothVersionsEvenAfterReload() async throws {
        let records = Records(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try #require(try await records.add(name: "Договор", text: "старый текст"))
        let file = try #require(first.text)
        try Data("из Файлов".utf8).write(to: file, options: .atomic)
        records.reload()
        let draft = try records.setText("правка", of: first, replacing: "старый текст")
        #expect(draft.name != first.name)
        #expect(try String(contentsOf: file, encoding: .utf8) == "из Файлов")
        #expect(records.text(of: draft) == "правка")
        #expect(try records.setText("новая правка", of: draft, replacing: "правка").name == draft.name)
        #expect(records.items.count == 2)
    }

    @Test func firstEditOfAnAudioOnlyRecordingAddsText() async throws {
        let records = Records(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try await tone(seconds: 1)
        defer { try? FileManager.default.removeItem(at: source) }
        let record = try #require(try await records.add(name: "Звук", text: "", audio: source))
        #expect(record.text == nil)
        let updated = try records.setText("слова", of: record, replacing: nil)
        #expect(updated.name == record.name && updated.files.count == 2)
        #expect(records.text(of: updated) == "слова")
    }

    @Test func editingAfterExternalDeletionDoesNotRecreateOriginal() async throws {
        let records = Records(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try #require(try await records.add(name: "План", text: "до"))
        let file = try #require(first.text)
        try FileManager.default.removeItem(at: file)
        let draft = try records.setText("после", of: first, replacing: "до")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(draft.name != first.name)
        #expect(records.text(of: draft) == "после")
    }

    @Test func failedInstallationRollsBackWithoutReplacingAnotherFile() throws {
        let fm = FileManager.default
        let records = Records(directory: directory)
        let staging = directory.appending(path: "staging")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let audio = staging.appending(path: "a.m4a"), text = staging.appending(path: "a.txt")
        let occupied = directory.appending(path: "План.txt")
        try Data([1]).write(to: audio)
        try Data([2]).write(to: text)
        try Data([3]).write(to: occupied)
        #expect(throws: (any Error).self) { try records.install([audio, text], as: "План") }
        #expect(!fm.fileExists(atPath: directory.appending(path: "План.m4a").path))
        #expect(try Data(contentsOf: audio) == Data([1]))
        #expect(try Data(contentsOf: occupied) == Data([3]))
    }

    @Test func brokenSoundThrowsAndLeavesNothing() async throws {
        let records = Records(directory: directory)
        await #expect(throws: (any Error).self) {
            try await records.add(text: "текст", audio: URL(filePath: "/нет/такого.caf"))
        }
        #expect(records.items.isEmpty)
    }
}

struct TimedWordsTests {
    @Test func `pieces are joined into words with times`() {
        let phrase = Phrase(text: "Сәлем, әлем", tokens: ["▁Сә", "лем", ",", "▁ә", "лем"], times: [0.2, 0.4, 0.5, 0.9, 1.1])
        #expect(phrase.words == [TimedWord(text: "Сәлем,", start: Double(Float(0.2))), TimedWord(text: "әлем", start: Double(Float(0.9)))])
        #expect(phrase.shifted(by: 10)[1].start > 10.8)
        #expect(Phrase(text: "другое", tokens: ["▁а"], times: [0]).words.isEmpty)
    }

    @Test func `edited text still follows the sound`() {
        let timing = zip(["Завтра", "встреча", "в", "офисе"], [0.0, 1, 2, 3]).map { TimedWord(text: $0, start: $1) }
        let content = ReadAlong(text: "Завтра большая встреча офисе", timing: timing)
        #expect(content.starts == [0, 0, 1, 3])
        #expect(content.index(at: 1.5) == 2)
        #expect(content.index(at: 9) == 3)
        #expect(ReadAlong(text: "совсем не то", timing: timing).lines.isEmpty)
        #expect(ReadAlong(text: "Завтра", timing: []).lines.isEmpty)
    }
}

@Test(arguments: Theme.allCases) func `theme icons are in the app`(theme: Theme) throws {
    guard let icon = theme.icon else { return }
    let icons = try #require(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any])
    #expect((icons["CFBundleAlternateIcons"] as? [String: Any])?[icon] != nil)
}

@Test func `license texts are in the app and readable`() throws {
    let files = try #require(Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: "Licenses"))
    #expect(files.count == 7)
    for file in files { #expect(try !String(contentsOf: file, encoding: .utf8).isEmpty) }
}

@Test func `interface language follows the iPhone language, else Kazakh`() {
    #expect(AppLanguage.system(preferred: ["ru-KZ"]) == .ru)
    #expect(AppLanguage.system(preferred: ["en-US"]) == .en)
    #expect(AppLanguage.system(preferred: ["kk-KZ"]) == .kk)
    #expect(AppLanguage.system(preferred: ["de-DE", "ru-RU"]) == .ru)
    #expect(AppLanguage.system(preferred: ["de-DE", "fr-FR"]) == .kk)
    #expect(AppLanguage.system(preferred: []) == .kk)
}

@Test func `chosen interface language is stored and read back`() throws {
    let store = try #require(UserDefaults(suiteName: "test.\(UUID())"))
    let interface = Interface(store: store)
    interface.select(.en)
    #expect(Interface(store: store).language == .en)
    store.set(AppLanguage.kk.rawValue, forKey: AppLanguage.key)
    interface.reload()
    #expect(interface.language == .kk)
}

@Test func `every string is translated into all three languages`() throws {
    // Каталоги лежат рядом с исходниками; тест запускается на Mac с проектом.
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    for path in ["App/Localizable.xcstrings", "Keyboard/Localizable.xcstrings", "App/InfoPlist.xcstrings", "Keyboard/InfoPlist.xcstrings"] {
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: path))) as! [String: Any]
        let strings = catalog["strings"] as! [String: [String: Any]]
        for (key, entry) in strings {
            let languages = entry["localizations"] as! [String: [String: [String: String]]]
            for language in ["kk", "ru", "en"] {
                let value = languages[language]?["stringUnit"]?["value"] ?? ""
                #expect(!value.isEmpty, "\(path): «\(key)» has no \(language)")
                // Подстановки должны совпадать с исходной строкой, иначе строка сломается при показе.
                let placeholders = { (text: String) in text.matches(of: /%(\d+\$)?[@dflu]+|%\.\d+f|%lld/).count }
                #expect(placeholders(value) == placeholders(key), "\(path): «\(key)» placeholders differ in \(language)")
            }
        }
    }
}

@Test func `the app translates a string into the chosen language`() {
    #expect(String(localized: "Сохранить", bundle: AppLanguage.kk.bundle) == "Сақтау")
    #expect(String(localized: "Сохранить", bundle: AppLanguage.en.bundle) == "Save")
    #expect(String(localized: "Сохранить", bundle: AppLanguage.ru.bundle) == "Сохранить")
}

@Test func `privacy policy has a full section in each language and the app shows the chosen one`() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let text = try String(contentsOf: root.appending(path: "PRIVACY.md"), encoding: .utf8)
    let kk = PrivacyText.paragraphs(in: text, for: .kk), ru = PrivacyText.paragraphs(in: text, for: .ru), en = PrivacyText.paragraphs(in: text, for: .en)
    #expect(kk.first?.hasPrefix("2026") == true)
    #expect(ru.first?.hasPrefix("Действует") == true)
    #expect(en.first?.hasPrefix("Effective") == true)
    // Каждый перевод на месте и ссылки не потеряны.
    #expect(kk.filter { $0.hasPrefix("#") }.count == ru.filter { $0.hasPrefix("#") }.count)
    for section in [kk, ru, en] { #expect(section.joined().contains("https://huggingface.co/privacy")) }
    #expect(!kk.joined().contains("Действует") && !ru.joined().contains("Эффективный") && !en.joined().contains("Действует"))
    #expect(Bundle.main.url(forResource: "PRIVACY", withExtension: "md") != nil)
}

@Test func `curtain edge moves from closed to open and the lower layers lag`() {
    let count = LaunchSplash.colors.count
    for index in 0..<count {
        #expect(Curtain.front(progress: 0, index: index, count: count) == -0.4)
        #expect(Curtain.front(progress: 1, index: index, count: count) > 1.4)
    }
    for progress in stride(from: 0.1, through: 0.9, by: 0.1) {
        let fronts = (0..<count).map { Curtain.front(progress: progress, index: $0, count: count) }
        #expect(fronts == fronts.sorted(by: >), "слои должны отставать друг от друга при \(progress)")
    }
}

@Test func `wordmark letters appear one after another and the name follows the language`() {
    #expect(LaunchSplash.letterOpacity(0, index: 0, count: 5) == 0)
    #expect(LaunchSplash.letterOpacity(1, index: 4, count: 5) == 1)
    #expect(LaunchSplash.letterOpacity(0.5, index: 0, count: 5) == 1)
    #expect(LaunchSplash.letterOpacity(0.5, index: 4, count: 5) == 0)
    #expect(LaunchSplash.word(.en) == "Hatshy")
    #expect(LaunchSplash.word(.kk) == "Хатшы")
    #expect(LaunchSplash.word(.ru) == "Хатшы")
}

@Test func `logo draws the wave first and the lines after`() {
    #expect(LogoMark.wave(0) == 0 && LogoMark.lines(0) == 0)
    #expect(LogoMark.wave(0.5) < 1 && LogoMark.lines(0.5) == 0)
    #expect(LogoMark.wave(1) == 1 && LogoMark.lines(1) == 1)
}
