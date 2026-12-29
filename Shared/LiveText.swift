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

/// Снимок только в памяти клавиатуры. Соседний текст чата не попадает в App Group.
nonisolated struct DictationCursor {
    let request: UUID
    let document: UUID
    let before: String
    let after: String

    init?(request: UUID, document: UUID, before: String?, after: String?, selected: String?, hasText: Bool) {
        guard selected?.isEmpty != false, before != nil || !hasText else { return nil }
        self.request = request
        self.document = document
        self.before = before ?? ""
        self.after = after ?? ""
    }
}

/// Без надёжной привязки к исходному полю пользователь вставляет результат сам.
nonisolated struct TextPatch: Equatable {
    let delete: Int
    let insert: String

    init?(start: DictationCursor, current: DictationCursor, inserted: String, target: String) {
        guard start.request == current.request, start.document == current.document, start.after == current.after else { return nil }
        let space = start.before.last?.isWhitespace == false ? " " : ""
        let expected = start.before + (inserted.isEmpty ? "" : space + inserted)
        guard current.before == expected else { return nil }
        let common = zip(inserted, target).prefix { $0 == $1 }.count
        delete = inserted.count - common
        insert = (inserted.isEmpty && !target.isEmpty ? space : "") + target.dropFirst(common)
    }
}
