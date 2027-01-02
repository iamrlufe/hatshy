import Foundation

/// Подсказки над клавиатурой: словарь плюс слова самого пользователя. Сам текст не меняет.
nonisolated final class Suggester {
    enum Suggestion: Equatable {
        /// Набранного слова нет в словаре: можно оставить как есть и запомнить.
        case typed(String)
        case word(String)

        var text: String { switch self { case .typed(let text), .word(let text): text } }
    }

    private let index: WordIndex
    /// Что клавиатура запомнила о словах пользователя.
    struct Memory: Codable, Equatable {
        var counts: [String: Int] = [:]
        /// Исправление этих слов пользователь отменил.
        var kept: Set<String> = []
    }

    private(set) var memory: Memory
    private var learned: [String: Int] { get { memory.counts } set { memory.counts = newValue } }
    /// Язык последних слов: на нём подсказываем охотнее.
    private var language = WordIndex.Language.kazakh

    init(index: WordIndex, memory: Memory = Memory()) {
        self.index = index
        self.memory = memory
        if memory.kept.count > 3000 { self.memory.kept.formIntersection(memory.counts.keys) }
    }

    /// На что заменить дописанное слово. `nil`, если оно верное или уверенности мало.
    func correction(before: String) -> String? {
        let word = Self.lastWord(before), low = word.lowercased()
        guard low.count >= 2, !low.contains("-"), !memory.kept.contains(low) else { return nil }
        // Заглавная внутри предложения — скорее всего имя, заглавные подряд — сокращение.
        guard !word.dropFirst().contains(where: \.isUppercase),
              word.first?.isUppercase != true || Self.startsSentence(String(before.dropLast(word.count))) else { return nil }
        let isKazakh = low.contains(where: "әіңғүұқөһ".contains), known = index.find(low), isRare = index.isRare(low)
        // Казахские буквы набраны нарочно: верное слово с ними не трогаем.
        if isKazakh, known != nil || isRare { return nil }
        let prefer = isKazakh ? .kazakh : language
        // Сначала только казахские буквы вместо русских: такая замена надёжнее поиска опечатки.
        if let match = index.matches(low, prefer: prefer, isWhole: true, allowsTypo: false, limit: 1).first {
            let frequency = index.frequency(match.index)
            // «х» может соответствовать и «һ», и «қ». Если исходное слово есть в словаре,
            // такая неоднозначная замена допустима только по выбору пользователя.
            if known != nil || isRare, zip(low, index.word(match.index)).contains(where: { $0 == "х" && $1 != "х" }) {
                return nil
            }
            if let known {
                // Набранное тоже слово, например русское «коп». Меняем, только когда пишут по-казахски и замена куда чаще.
                // Казахское слово без казахских букв («жаксы») бывает и частой ошибкой из текстов: там нужен больший перевес.
                let margin = index.languages(known).contains(.kazakh) && index.frequency(known) >= 60 ? 80 : 45
                guard prefer == .kazakh, frequency - index.frequency(known) >= margin else { return nil }
            } else if frequency < (isRare ? 110 : 30) {
                return nil
            }
            return Self.matchCase(index.word(match.index), word)
        }
        // Опечатка: только если такого слова нет вовсе, а замена частая и заметно лучше второй.
        // У имени в начале предложения тоже заглавная буква. Другие слова оставляем в подсказках.
        guard word.first?.isUppercase != true, low.count >= 4, known == nil, !isRare,
              (learned[low] ?? 0) < 3 else { return nil }
        // Между похожими кандидатами мягко предпочитаем того, кто в словаре идёт после предыдущего слова.
        let followers = Self.previousWord(before, word).flatMap(index.find).map(index.next) ?? []
        let best = index.matches(low, prefer: prefer, isWhole: true, limit: 4)
            .map { ($0, $0.score + (followers.contains($0.index) ? Self.contextBonus : 0)) }.sorted { $0.1 > $1.1 }
        // Замена на далёкую клавишу («телеграм» → «телеграф») — слабый довод: берём её, только если слово очень частое.
        guard let (match, score) = best.first, index.frequency(match.index) >= (match.cost >= WordIndex.farKeyCost ? 130 : 85),
              best.count < 2 || score - best[1].1 >= 25 else { return nil }
        let candidate = index.word(match.index)
        // Не заменяем сразу несколько явно набранных казахских букв русскими.
        if isKazakh, low.filter({ "әіңғүұқөһ".contains($0) }).count >= 2,
           !candidate.contains(where: "әіңғүұқөһ".contains) { return nil }
        return Self.matchCase(candidate, word)
    }

    /// Пользователь оставил слово как есть: больше его не исправляем.
    func keep(_ word: String) {
        let low = word.lowercased()
        guard (2...30).contains(low.count), low.allSatisfy(Self.isLetter) else { return }
        learn(word, isChosen: true)
        memory.kept.insert(low)
        if memory.kept.count > 3000 {
            memory.kept.formIntersection(learned.keys)
            memory.kept.insert(low)
            if memory.kept.count > 3000, let old = memory.kept.first(where: { $0 != low }) {
                memory.kept.remove(old)
            }
        }
    }

    func suggestions(before: String, after: String = "", correction: String? = nil) -> [Suggestion] {
        let word = Self.lastWord(before) + Self.firstWord(after)
        guard !word.isEmpty else { return nextWords(before) }
        let low = word.lowercased()
        // Пишет казахскими буквами — значит, по-казахски.
        let prefer = low.contains(where: "әіңғүұқөһ".contains) ? .kazakh : language
        var scores = Dictionary(index.matches(low, prefer: prefer).map { (index.word($0.index), $0.score) }, uniquingKeysWith: max)
        for (own, count) in learned where own != low && own.hasPrefix(low) && isTrusted(own, count) {
            let own = index.find(own).map(index.word) ?? own
            scores[own] = max(scores[own] ?? 0, 190 + min(count, 20) * 3)
        }
        let best = scores.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { Suggestion.word(Self.matchCase($0.key, word)) }
        let isKnown = correction == nil && (index.find(low) != nil || isTrusted(low, learned[low] ?? 0))
        // Слово, которое подставится само, стоит первым после набранного.
        let fix = correction.map { [Suggestion.word($0)] } ?? []
        return Array(((isKnown || word.count < 2 ? [] : [.typed(word)]) + fix + best.filter { !fix.contains($0) }).prefix(3))
    }

    private lazy var firstLetters = index.nextLetters(after: "")

    func nextLetters(before: String) -> [Character: Double] {
        let word = Self.lastWord(before)
        return word.isEmpty ? firstLetters : index.nextLetters(after: word)
    }

    private func nextWords(_ before: String) -> [Suggestion] {
        let isStart = Self.startsSentence(before)
        guard !isStart else { return ["Сәлем", "Қалайсың", "Рахмет"].map(Suggestion.word) }
        guard before.last == " " else { return [] }
        let previous = Self.lastWord(String(before.dropLast()))
        return (index.find(previous).map(index.next) ?? []).map { .word(index.word($0)) }
    }

    /// Слово дописано. Случайная опечатка не должна стать подсказкой, поэтому незнакомое нужно набрать трижды.
    func learn(_ word: String, isChosen: Bool = false) {
        let low = word.lowercased()
        guard (2...30).contains(low.count), low.allSatisfy(Self.isLetter) else { return }
        if let known = index.find(low) {
            let languages = index.languages(known)
            if languages == .kazakh || languages == .russian { language = languages }
        }
        learned[low, default: 0] += isChosen ? 3 : 1
        // shortcut: хранится 3000 слов, редкие выбрасываются разом; менять, если список станет тесным.
        if learned.count > 3000 { learned = learned.filter { $0.value > 1 } }
        if learned.count > 3000 { learned = Dictionary(uniqueKeysWithValues: learned.sorted { $0.value > $1.value }.prefix(2000).map { ($0.key, $0.value) }) }
    }

    func forget() { memory = Memory(); language = .kazakh }

    private func isTrusted(_ word: String, _ count: Int) -> Bool { count >= 3 || (count > 0 && index.find(word) != nil) }

    // MARK: Текст

    static func isLetter(_ character: Character) -> Bool { character.isLetter || character == "-" }
    static func lastWord(_ text: String) -> String { String(text.reversed().prefix(while: isLetter).reversed()) }
    /// Слово перед `word` в конце `before`. Только через пробел: знак препинания обрывает связь слов.
    static func previousWord(_ before: String, _ word: String) -> String? {
        let head = before.dropLast(word.count)
        guard head.last == " " else { return nil }
        let previous = lastWord(String(head.dropLast()))
        return previous.isEmpty ? nil : previous
    }

    /// Прибавка кандидату, который чаще всего идёт после предыдущего слова. Меньше разрыва в 25, нужного для уверенности, но заметна.
    private static let contextBonus = 30

    static func firstWord(_ text: String) -> String { String(text.prefix(while: isLetter)) }

    static func startsSentence(_ before: String) -> Bool {
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last else { return true }
        return last.isNewline || (".!?…".contains(last) && before.last?.isWhitespace == true)
    }

    private static func matchCase(_ word: String, _ typed: String) -> String {
        if typed.count > 1, typed == typed.uppercased(), typed != typed.lowercased() { return word.uppercased() }
        if typed.first?.isUppercase == true { return word.prefix(1).uppercased() + word.dropFirst() }
        return word
    }
}
