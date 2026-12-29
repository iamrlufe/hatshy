import Foundation

/// Слово и время, когда его произнесли, в секундах от начала записи.
nonisolated struct TimedWord: Codable, Equatable {
    var text: String
    var start: Double
}

/// Расшифровка куска: текст и время его слов.
nonisolated struct Phrase {
    var text = ""
    var words: [TimedWord] = []

    init() {}

    /// Модель отдаёт время кусочков слов. Кусочки складываются в тот же текст, поэтому слово ищем по числу букв до него.
    init(text: String, tokens: [String], times: [Float]) {
        self.text = text
        var letterTimes: [Double] = []
        for (token, time) in zip(tokens, times) {
            letterTimes += Array(repeating: Double(time), count: token.count { !$0.isWhitespace && $0 != "▁" })
        }
        let words = text.split(whereSeparator: \.isWhitespace)
        // Не сошлось — лучше без подсветки, чем с неверной.
        guard letterTimes.count == words.reduce(0, { $0 + $1.count }) else { return }
        var letter = 0
        for word in words {
            self.words.append(TimedWord(text: String(word), start: letterTimes[letter]))
            letter += word.count
        }
    }

    init(text: String, words: [TimedWord]) {
        self.text = text
        self.words = words
    }

    /// `offset` — где кусок начинается в записи.
    func shifted(by offset: Double) -> [TimedWord] { words.map { TimedWord(text: $0.text, start: $0.start + offset) } }
}

/// Текст для чтения вслед за звуком. Правки не мешают: новые слова берут время соседних.
nonisolated struct ReadAlong: Equatable {
    struct Line: Identifiable, Equatable {
        let id: Int
        var words: [TimedWord]
    }
    private(set) var lines: [Line] = []
    private(set) var starts: [Double] = []

    init(text: String = "", timing: [TimedWord] = []) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, !timing.isEmpty else { return }
        let old = timing.map(\.text)
        var inserted = Set<Int>(), removed = Set<Int>()
        for change in words.difference(from: old) {
            switch change {
            case .insert(let offset, _, _): inserted.insert(offset)
            case .remove(let offset, _, _): removed.insert(offset)
            }
        }
        // Переписан весь текст: следить не за чем.
        guard inserted.count < words.count else { return }
        var kept = timing.indices.lazy.filter { !removed.contains($0) }.makeIterator()
        var time = 0.0
        var line: [TimedWord] = []
        for (i, word) in words.enumerated() {
            if !inserted.contains(i), let index = kept.next() { time = timing[index].start }
            starts.append(time)
            line.append(TimedWord(text: word, start: time))
            // Строками по одному-два предложения: за ними удобно следить и прокручивать.
            if line.count >= 40 || line.count >= 8 && ".!?…".contains(word.last!) { flush() }
        }
        flush()

        func flush() {
            guard !line.isEmpty else { return }
            lines.append(Line(id: starts.count - line.count, words: line))
            line = []
        }
    }

    /// Номер слова, которое звучит сейчас.
    func index(at time: Double) -> Int? {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }
}
