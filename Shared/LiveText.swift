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

/// Правка уже вставленного текста: сколько символов стереть и что дописать.
nonisolated struct TextPatch: Equatable {
    var delete = 0
    var insert = ""

    /// `context` — текст перед курсором. Если там не то, что вставляли мы (человек дописал или переставил курсор),
    /// ничего не стираем, только дописываем новые слова.
    init(inserted: String, target: String, context: String?) {
        let common = zip(inserted, target).prefix { $0 == $1 }.count
        let tail = String(inserted.dropFirst(common))
        if tail.isEmpty || context?.hasSuffix(tail) == true {
            delete = tail.count
            insert = String(target.dropFirst(common))
        } else {
            let known = inserted.split(separator: " ").count
            let new = target.split(separator: " ").dropFirst(known).joined(separator: " ")
            insert = new.isEmpty ? "" : " " + new
        }
    }
}
