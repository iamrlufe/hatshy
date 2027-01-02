import Foundation

/// Последнее слово на ходу часто ещё не договорено, поэтому надёжными считаются только слова,
/// которые совпали в двух расшифровках подряд.
nonisolated struct StableText {
    private var previous: [Substring] = []

    mutating func update(_ text: String) -> String {
        let words = text.split(separator: " ")
        let stable = zip(previous, words).prefix { $0 == $1 }.map(\.1)
        previous = words
        return stable.joined(separator: " ")
    }

    mutating func reset() { previous = [] }
}

/// Место диктовки. Соседний текст чата остаётся в памяти клавиатуры и не попадает в App Group.
nonisolated struct DictationCursor {
    let request: UUID
    let document: UUID
    private(set) var before: String
    let after: String

    init?(request: UUID, document: UUID, before: String?, after: String?, selected: String?, hasText: Bool) {
        guard selected?.isEmpty != false, before != nil || !hasText else { return nil }
        self.request = request
        self.document = document
        self.before = before ?? ""
        self.after = after ?? ""
    }

    /// После перезапуска одного совпадения длины текста недостаточно.
    /// Продолжаем только в том же документе рядом с уже вставленной фразой.
    init?(resuming saved: DictationProgress, at current: DictationCursor) {
        guard saved.request == current.request, saved.document == current.document,
              !saved.text.isEmpty, current.before.hasSuffix(saved.text) else { return nil }
        let prefix = current.before.dropLast(saved.text.count)
        guard prefix.last?.isWhitespace != false else { return nil }
        self = current
        before = String(prefix)
    }
}

/// Что клавиатура уже вставила и в какое поле.
nonisolated struct DictationProgress: Codable, Equatable {
    var request: UUID
    let document: UUID
    var text = ""

    /// Предлагаем сократить ручную вставку только при видимом совпадении всей
    /// предыдущей фразы. При смене поля или правке пользователь получает весь текст.
    func rest(of target: String, in field: String, document: UUID, hasText: Bool) -> String {
        guard self.document == document, hasText, !text.isEmpty else { return target }
        func words(_ value: String) -> [Substring] { value.split { !$0.isLetter && !$0.isNumber } }
        let visible = words(field), expected = words(text)
        guard !expected.isEmpty, visible.contains(expected) else { return target }
        if target == text { return "" }
        guard target.hasPrefix(text + " ") else { return target }
        return String(target.dropFirst(text.count + 1))
    }
}

/// Проверяем запрос, документ и контекст курсора до изменения текста.
nonisolated struct TextPatch: Equatable {
    let delete: Int
    let insert: String

    init?(start: DictationCursor, current: DictationCursor, inserted: String, target: String) {
        guard start.request == current.request, start.document == current.document, start.after == current.after else { return nil }
        let space = start.before.last?.isWhitespace == false ? " " : ""
        let expected = start.before + (inserted.isEmpty ? "" : space + inserted)
        let common = zip(inserted, target).prefix { $0 == $1 }.count
        delete = inserted.count - common
        insert = (inserted.isEmpty && !target.isEmpty ? space : "") + target.dropFirst(common)
        guard current.before != expected else { return }
        // Длинный текст iOS отдаёт не с начала: сверяем видимый конец, он должен начинаться с целого слова.
        guard !current.before.isEmpty, current.before.count >= delete, expected.hasSuffix(current.before),
              expected.dropLast(current.before.count).last?.isWhitespace == true || current.before.first?.isWhitespace == true
        else { return nil }
    }
}
