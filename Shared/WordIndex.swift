import Foundation

/// Словарь клавиатуры: слова по алфавиту в файле, отображённом в память (расширению iOS даёт её мало).
/// Файл собирает `Tools/build_words.py`.
nonisolated final class WordIndex {
    struct Language: OptionSet {
        let rawValue: UInt8
        static let kazakh = Language(rawValue: 1)
        static let russian = Language(rawValue: 2)
    }

    struct Match: Equatable {
        let index: Int
        var score: Int
        /// Есть опечатка, а не только русские буквы вместо казахских.
        var hasTypo = false
        /// Сколько стоила замена или пропуск: чем больше, тем слабее довод, что это опечатка.
        var cost = 0
    }

    private static let alphabet = Array("-аәбвгғдеёжзийкқлмнңоөпрстуұүфхһцчшщъыіьэюя")
    private static let codes = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, UInt8($0 + 1)) })
    /// Русская буква вместо казахской: так пишут, когда казахской раскладки нет под рукой.
    private static let lookalikes = table(["а": "ә", "г": "ғ", "и": "і", "е": "ё", "к": "қ", "н": "ң", "о": "ө", "у": "үұ", "х": "һқ", "ы": "і",
                                           "ү": "ұ", "ұ": "ү", "і": "и", "ә": "а", "ө": "о", "қ": "к", "ғ": "г", "ң": "н"])
    /// Соседи по клавиатуре: в том же ряду и в рядах выше и ниже. Положение клавиш — как в `KeyGrid`:
    /// казахский ряд из 9 клавиш растянут на ширину 11, а нижний ряд сдвинут клавишей Shift.
    private static let neighbours: [[UInt8]] = {
        let rows: [(keys: String, pitch: Double, start: Double)] = [("әіңғүұқөһ", 11.0 / 9, 0.5), ("йцукенгшщзх", 1, 0.5),
                                                                    ("фывапролджэ", 1, 0.5), ("ячсмитьбю", 1, 1.5)]
        let keys = rows.enumerated().flatMap { row, line in line.keys.enumerated().map { (letter: $1, row: row, x: (Double($0) + line.start) * line.pitch) } }
        var result: [Character: String] = [:]
        for key in keys {
            for other in keys where other.letter != key.letter {
                // В ряду — соседняя клавиша; в соседнем ряду — клавиша, перекрывающая эту по ширине.
                let isNear = other.row == key.row ? abs(other.x - key.x) < 1.3 : abs(other.row - key.row) == 1 && abs(other.x - key.x) < 1
                if isNear { result[key.letter, default: ""].append(other.letter) }
            }
        }
        return table(result)
    }()

    /// Цена замены на далёкую клавишу: так ошибаются редко, и слово, где это единственная «опечатка», чаще просто другое.
    static let farKeyCost = 65

    private static func table(_ source: [Character: String]) -> [[UInt8]] {
        var result = [[UInt8]](repeating: [], count: alphabet.count + 1)
        for (key, values) in source { result[Int(codes[key]!)] = values.compactMap { codes[$0] } }
        return result
    }

    let count: Int
    private let data: NSData
    private let bytes: UnsafeRawBufferPointer
    private let nextsAt: Int, scoresAt: Int, flagsAt: Int, lettersAt: Int, rareAt: Int

    init?(url: URL) {
        // Указатель живёт, пока жив `data`; размеры сверяем до первого обращения.
        guard let data = try? NSData(contentsOf: url, options: .alwaysMapped), data.length >= 16 else { return nil }
        self.data = data
        bytes = UnsafeRawBufferPointer(start: data.bytes, count: data.length)
        count = Int(bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
        let letters = Int(bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self))
        let rare = Int(bytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self))
        nextsAt = 16 + 4 * (count + 1)
        scoresAt = nextsAt + 12 * count
        flagsAt = scoresAt + count
        lettersAt = flagsAt + count
        rareAt = lettersAt + letters
        guard bytes.prefix(4).elementsEqual("HKW2".utf8), rare > 0, data.length == rareAt + rare else { return nil }
    }

    // MARK: Слова

    func word(_ index: Int) -> String {
        let range = letters(index)
        var word = String(range.map { Self.alphabet[Int(bytes[$0]) - 1] })
        if bytes[flagsAt + index] & 4 != 0 { word = word.prefix(1).uppercased() + word.dropFirst() }
        return word
    }

    func languages(_ index: Int) -> Language { Language(rawValue: bytes[flagsAt + index] & 3) }

    func find(_ word: String) -> Int? {
        guard let typed = Self.encode(word) else { return nil }
        var range = 0..<count
        for (depth, code) in typed.enumerated() {
            range = narrow(range, depth, code)
            if range.isEmpty { return nil }
        }
        return length(range.lowerBound) == typed.count ? range.lowerBound : nil
    }

    func frequency(_ index: Int) -> Int { Int(bytes[scoresAt + index]) }

    /// Правильное, но редкое слово: в подсказках его нет, исправлять его нельзя. Изредка ошибается в сторону «да».
    func isRare(_ word: String) -> Bool {
        guard let typed = Self.encode(word) else { return false }
        let hash = typed.reduce(0xCBF2_9CE4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
        let first = hash & 0xFFFF_FFFF, step = hash >> 32 | 1, bits = UInt64(bytes.count - rareAt) * 8
        return (0..<UInt64(6)).allSatisfy {
            let bit = Int((first + $0 * step) % bits)
            return bytes[rareAt + bit >> 3] & (1 << UInt8(bit & 7)) != 0
        }
    }

    /// Слова, которые чаще всего идут следом.
    func next(after index: Int) -> [Int] {
        (0..<3).map { Int(bytes.loadUnaligned(fromByteOffset: nextsAt + 12 * index + 4 * $0, as: UInt32.self)) }.filter { $0 < count }
    }

    /// С какой вероятностью после набранного идёт каждая буква. Пусто, если таких слов нет.
    func nextLetters(after prefix: String) -> [Character: Double] {
        guard let typed = Self.encode(prefix) else { return [:] }
        var range = 0..<count
        for (depth, code) in typed.enumerated() { range = narrow(range, depth, code) }
        var sums = [Double](repeating: 0, count: Self.alphabet.count + 1)
        for index in range {
            // Оценки в словаре логарифмические.
            sums[Int(letter(index, typed.count))] += Self.weights[Int(bytes[scoresAt + index])] * (languages(index).contains(.kazakh) ? 4 : 1)
        }
        sums[0] = 0
        let total = sums.reduce(0, +)
        guard total > 0 else { return [:] }
        return Dictionary(uniqueKeysWithValues: Self.alphabet.enumerated().map { ($1, sums[$0 + 1] / total) })
    }

    private static let weights = (0...255).map { exp2(Double($0) / 18) }

    // MARK: Подсказки

    /// Продолжения и исправления набранного, лучшие первыми. Само набранное слово не возвращается.
    func matches(_ word: String, prefer: Language, isWhole: Bool = false, allowsTypo: Bool = true, limit: Int = 6) -> [Match] {
        guard let typed = Self.encode(word), !typed.isEmpty else { return [] }
        var search = Search(typed: typed, prefer: prefer, isWhole: isWhole, allowsTypo: allowsTypo && typed.count >= 3, limit: limit)
        walk(&search, 0..<count, depth: 0, at: 0, cost: 0, hasTypo: false)
        return search.best
    }

    private struct Search {
        let typed: [UInt8], prefer: Language, isWhole: Bool, allowsTypo: Bool, limit: Int
        var best: [Match] = []

        mutating func add(_ index: Int, _ score: Int, _ hasTypo: Bool, _ cost: Int) {
            if let old = best.firstIndex(where: { $0.index == index }) {
                guard best[old].score < score else { return }
                best.remove(at: old)
            } else if best.count == limit {
                guard best[limit - 1].score < score else { return }
                best.removeLast()
            }
            best.insert(Match(index: index, score: score, hasTypo: hasTypo, cost: cost), at: best.firstIndex { $0.score < score } ?? best.count)
        }
    }

    /// Идёт по набранному и по словарю одновременно. Казахская буква вместо русской стоит дёшево,
    /// опечатка дороже и допускается одна.
    private func walk(_ search: inout Search, _ range: Range<Int>, depth: Int, at: Int, cost: Int, hasTypo: Bool) {
        guard !range.isEmpty else { return }
        let typed = search.typed
        guard at < typed.count else { return collect(&search, range, depth, cost, hasTypo) }
        let code = typed[at]
        walk(&search, narrow(range, depth, code), depth: depth + 1, at: at + 1, cost: cost, hasTypo: hasTypo)
        for other in Self.lookalikes[Int(code)] {
            walk(&search, narrow(range, depth, other), depth: depth + 1, at: at + 1, cost: cost + 9, hasTypo: hasTypo)
        }
        guard !hasTypo, search.allowsTypo else { return }
        let near = Self.neighbours[Int(code)]
        for other in 1...UInt8(Self.alphabet.count) where other != code {
            let next = narrow(range, depth, other)
            guard !next.isEmpty else { continue }
            walk(&search, next, depth: depth + 1, at: at + 1, cost: cost + (near.contains(other) ? 45 : Self.farKeyCost), hasTypo: true)
            walk(&search, next, depth: depth + 1, at: at, cost: cost + 50, hasTypo: true)
        }
        walk(&search, range, depth: depth, at: at + 1, cost: cost + 55, hasTypo: true)
        if at + 1 < typed.count, typed[at + 1] != code {
            let swapped = narrow(narrow(range, depth, typed[at + 1]), depth + 1, code)
            walk(&search, swapped, depth: depth + 2, at: at + 2, cost: cost + 45, hasTypo: true)
        }
    }

    private func collect(_ search: inout Search, _ range: Range<Int>, _ depth: Int, _ cost: Int, _ hasTypo: Bool) {
        for index in range {
            let rest = length(index) - depth
            // Набрано ровно это слово: подсказывать нечего.
            if cost == 0, rest == 0 { continue }
            if search.isWhole, rest > 0 { continue }
            // Полное слово вероятнее, чем опечатка в начале длинного.
            var score = Int(bytes[scoresAt + index]) - cost - (rest == 0 ? 0 : 12 + 2 * min(rest, 8))
            if !languages(index).isDisjoint(with: search.prefer) { score += 40 }
            if search.best.count < search.limit || score > search.best[search.limit - 1].score { search.add(index, score, hasTypo, cost) }
        }
    }

    // MARK: Файл

    private static func encode(_ word: String) -> [UInt8]? {
        let encoded = word.lowercased().compactMap { codes[$0] }
        return encoded.count == word.count ? encoded : nil
    }

    private func offset(_ index: Int) -> Int { Int(bytes.loadUnaligned(fromByteOffset: 16 + 4 * index, as: UInt32.self)) }
    private func letters(_ index: Int) -> Range<Int> { lettersAt + offset(index)..<lettersAt + offset(index + 1) }
    private func length(_ index: Int) -> Int { offset(index + 1) - offset(index) }
    /// 0, если слово короче: такие стоят раньше.
    private func letter(_ index: Int, _ depth: Int) -> UInt8 {
        let range = letters(index)
        return depth < range.count ? bytes[range.lowerBound + depth] : 0
    }

    /// Часть диапазона, где на месте `depth` стоит буква `code`.
    private func narrow(_ range: Range<Int>, _ depth: Int, _ code: UInt8) -> Range<Int> {
        guard !range.isEmpty else { return range }
        func lower(_ target: UInt8) -> Int {
            var low = range.lowerBound, high = range.upperBound
            while low < high {
                let middle = (low + high) / 2
                if letter(middle, depth) < target { low = middle + 1 } else { high = middle }
            }
            return low
        }
        let start = lower(code)
        return start < range.upperBound && letter(start, depth) == code ? start..<lower(code + 1) : start..<start
    }
}
