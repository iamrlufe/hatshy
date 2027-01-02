import UIKit

/// Набор: вводит нажатое, следит за заглавными и показывает подсказки.
@Observable
final class Typing {
    private(set) var suggestions: [Suggester.Suggestion] = []
    /// Слово, которое подставится само по пробелу: в подсказках оно выделено.
    private(set) var correction: String?
    @ObservationIgnored weak var controller: UIInputViewController?
    @ObservationIgnored weak var grid: KeyGrid?
    @ObservationIgnored private let suggester: Suggester?
    /// Пробел после подсказки поставили мы: перед знаком препинания его нужно убрать.
    @ObservationIgnored private var hasAutoSpace = false
    /// Последнее исправление, пока его можно отменить: что стояло и что стоит теперь вместе со знаком.
    @ObservationIgnored private var undo: (original: String, inserted: String)?
    @ObservationIgnored private var document: UUID?
    @ObservationIgnored private var lastSpace = Date.distantPast
    @ObservationIgnored private var unsaved = 0
    private static let file = URL.applicationSupportDirectory.appending(path: "learned.json")

    init() {
        let data = try? Data(contentsOf: Self.file)
        let memory = data.flatMap { data in
            (try? JSONDecoder().decode(Suggester.Memory.self, from: data))
                // Файл первой версии: только счётчики.
                ?? (try? JSONDecoder().decode([String: Int].self, from: data)).map { Suggester.Memory(counts: $0) }
        }
        suggester = Bundle.main.url(forResource: "words", withExtension: "bin").flatMap(WordIndex.init)
            .map { Suggester(index: $0, memory: memory ?? .init()) }
    }

    private var proxy: (any UITextDocumentProxy)? { controller?.textDocumentProxy }
    private var before: String { proxy?.documentContextBeforeInput ?? "" }
    private var mode: FieldMode {
        guard let proxy else { return .off }
        return FieldMode(keyboardType: proxy.keyboardType, returnKey: proxy.returnKeyType, autocorrection: proxy.autocorrectionType,
                         isSecure: proxy.isSecureTextEntry, contentType: proxy.textContentType ?? nil)
    }
    /// Исправлять и запоминать слова можно только в обычном тексте.
    private var isPlainText: Bool { mode == .full }

    func press(_ key: Key, _ text: String) {
        guard let proxy else { return }
        resetIfNeeded(proxy)
        let undo = undo
        self.undo = nil
        switch key {
        case .text:
            let isPunctuation = text.count == 1 && ".,!?:;)»…".contains(text)
            if isPunctuation, hasAutoSpace, before.last == " " { proxy.deleteBackward() }
            if text.allSatisfy(Suggester.isLetter) { proxy.insertText(text) } else { finishWord(text) }
            hasAutoSpace = false
            if grid?.shift == .on { grid?.shift = .off }
        case .space:
            let old = before
            // Два пробела подряд — точка.
            if old.last == " ", old.dropLast().last?.isLetter == true, Date.now.timeIntervalSince(lastSpace) < 0.5 {
                proxy.deleteBackward()
                proxy.insertText(". ")
            } else {
                finishWord(" ")
            }
            lastSpace = .now
            hasAutoSpace = false
            grid?.isSymbols = false
        case .enter:
            finishWord("\n")
            hasAutoSpace = false
        case .delete:
            if let undo, before.hasSuffix(undo.inserted) {
                for _ in 0..<undo.inserted.count { proxy.deleteBackward() }
                proxy.insertText(undo.original)
                keep(undo.original)
            } else {
                proxy.deleteBackward()
            }
            hasAutoSpace = false
        case .page: grid?.isSymbols.toggle()
        case .globe: controller?.advanceToNextInputMode()
        case .shift: break
        }
        // Удаление на пустом месте и ввод могут не вызвать textDidChange, поэтому обновляем сами.
        refresh()
    }

    /// Заменяет слово под курсором выбранным.
    func choose(_ suggestion: Suggester.Suggestion) {
        guard let proxy else { return }
        guard proxy.selectedText?.isEmpty != false else { return }
        grid?.feedback(.space)
        let after = proxy.documentContextAfterInput ?? ""
        let head = Suggester.lastWord(before), tail = Suggester.firstWord(after)
        if !tail.isEmpty { proxy.adjustTextPosition(byCharacterOffset: tail.count) }
        if head + tail != suggestion.text {
            for _ in 0..<(head + tail).count { proxy.deleteBackward() }
            proxy.insertText(suggestion.text)
        }
        // Правка в середине текста: там пробел или знак уже стоит.
        if after.dropFirst(tail.count).isEmpty {
            proxy.insertText(" ")
            hasAutoSpace = true
        }
        undo = nil
        if case .typed(let word) = suggestion { keep(word) } else { learn(suggestion.text, isChosen: true) }
        if grid?.shift == .on { grid?.shift = .off }
        refresh()
    }

    private func resetIfNeeded(_ proxy: any UITextDocumentProxy) {
        guard document != proxy.documentIdentifier || proxy.selectedText?.isEmpty == false else { return }
        document = proxy.documentIdentifier
        undo = nil
        hasAutoSpace = false
        lastSpace = .distantPast
    }

    func refresh() {
        guard let proxy else { return }
        resetIfNeeded(proxy)
        let before = before
        let after = proxy.documentContextAfterInput ?? ""
        correction = findCorrection(before, after)
        let mode = mode
        // В поиске только дополнения набираемого слова: подсказки для начала предложения там ни к чему.
        let hasWord = !(Suggester.lastWord(before) + Suggester.firstWord(after)).isEmpty
        suggestions = proxy.selectedText?.isEmpty != false && (mode == .full || (mode == .suggestionsOnly && hasWord)) ? suggester?.suggestions(before: before, after: after, correction: correction) ?? [] : []
        grid?.likely = mode == .off ? [:] : suggester?.nextLetters(before: before) ?? [:]
        grid?.returnKey = proxy.returnKeyType ?? .default
        guard let grid, grid.shift != .locked else { return }
        switch proxy.autocapitalizationType ?? .sentences {
        case .none: break
        case .allCharacters: grid.shift = .on
        case .words: grid.shift = before.last?.isWhitespace ?? true ? .on : .off
        default: grid.shift = Suggester.startsSentence(before) ? .on : .off
        }
    }

    private func findCorrection(_ before: String, _ after: String) -> String? {
        // Правка в середине слова: пользователь занят им сам.
        guard isPlainText, KeyboardSettings.isOn(KeyboardSettings.autocorrection), after.first.map(Suggester.isLetter) != true else { return nil }
        return suggester?.correction(before: before)
    }

    /// Слово дописано: исправляет его, если нужно, и ставит пробел или знак.
    private func finishWord(_ separator: String) {
        guard let proxy else { return }
        guard proxy.selectedText?.isEmpty != false else {
            proxy.insertText(separator)
            return
        }
        let before = before, word = Suggester.lastWord(before)
        if let fixed = findCorrection(before, proxy.documentContextAfterInput ?? "") {
            for _ in 0..<word.count { proxy.deleteBackward() }
            proxy.insertText(fixed + separator)
            undo = (word, fixed + separator)
            learn(fixed, isChosen: false)
        } else {
            learn(word, isChosen: false)
            proxy.insertText(separator)
        }
    }

    private func keep(_ word: String) {
        guard isPlainText else { return }
        suggester?.keep(word)
        unsaved += 1
    }

    private func learn(_ word: String, isChosen: Bool) {
        guard isPlainText else { return }
        suggester?.learn(word, isChosen: isChosen)
        unsaved += 1
        if unsaved >= 20 { save() }
    }

    func save() {
        guard unsaved > 0, let suggester, let data = try? JSONEncoder().encode(suggester.memory) else { return }
        do {
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            unsaved = 0
        } catch {
            // Оставляем изменения в памяти до следующей попытки.
        }
    }

    /// Пользователь нажал в приложении «Забыть мои слова».
    func forgetIfAsked() {
        guard let date = Handoff.shared?.forgetWordsRequest,
              date.timeIntervalSince1970 > UserDefaults.standard.double(forKey: "forgotAt") else { return }
        suggester?.forget()
        unsaved = 0
        do {
            try FileManager.default.removeItem(at: Self.file)
        } catch CocoaError.fileNoSuchFile {
            // Файл мог ещё не появиться.
        } catch {
            // Не подтверждаем удаление. Повторим его при следующем открытии.
            return
        }
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: "forgotAt")
    }
}
