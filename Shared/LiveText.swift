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

    /// iOS может перезапустить клавиатуру посреди диктовки. Место находится снова, если перед курсором стоит то,
    /// что мы вставили, а пока не вставляли — если текста вокруг курсора столько же, сколько было.
    init?(resuming saved: DictationProgress, at current: DictationCursor) {
        guard saved.request == current.request, current.before.hasSuffix(saved.text),
              !saved.text.isEmpty || saved.around == current.around else { return nil }
        self = current
        before = String(current.before.dropLast(saved.text.count))
    }

    var around: [Int] { [before.count, after.count] }
}

/// Что клавиатура уже вставила и в какое поле.
nonisolated struct DictationProgress: Codable, Equatable {
    var request: UUID
    /// Последний известный номер поля: после возврата из приложения iOS выдаёт тому же полю новый.
    var document: UUID
    /// Сколько символов было видно вокруг курсора. Сам текст чата не сохраняем.
    var around: [Int] = []
    var text = ""

    /// Что осталось вставить вручную. `field` — видимый текст вокруг курсора: iOS отдаёт его только до конца предложения,
    /// поэтому в том же непустом поле вставленное считаем на месте. Поле пустое или другое — это весь текст: лучше повтор, чем потеря.
    func rest(of target: String, in field: String, document: UUID, hasText: Bool) -> String {
        let done = text.split(separator: " "), words = target.split(separator: " ")
        // Знаки не сравниваем: человек мог поставить запятую сразу после вставленного.
        func bare(_ text: String) -> [Substring] { text.split { !$0.isLetter && !$0.isNumber } }
        let own = bare(text), visible = bare(field)
        // Конец вставленного мог измениться, начало — не попасть в видимую часть поля.
        guard !own.isEmpty, (document == self.document && hasText)
            || visible.contains(Array(own.prefix(3))) || visible.contains(Array(own.suffix(3))) else { return target }
        let common = zip(done, words).prefix { $0 == $1 }.count
        return words.dropFirst(common).joined(separator: " ")
    }
}

/// Правка уже вставленного текста. Если вокруг курсора не то, что было при нажатии на микрофон, плюс вставленное нами,
/// правки нет. Номер поля не сверяем: он меняется, пока человек ходит в приложение и обратно.
nonisolated struct TextPatch: Equatable {
    let delete: Int
    let insert: String

    init?(start: DictationCursor, current: DictationCursor, inserted: String, target: String) {
        guard start.request == current.request, start.after == current.after else { return nil }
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
