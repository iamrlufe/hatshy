// Замер автозамены Т9 без симулятора. Собирается скриптом Tools/t9_eval.sh вместе с Shared/WordIndex.swift и Shared/Suggester.swift.
// Опечатки делаются по геометрии настоящей раскладки (Keyboard/KeyGrid.swift), независимо от кода словаря:
// иначе замер «до» и «после» подгонялся бы под проверяемую модель.
import Foundation

// MARK: Случайность и геометрия

struct RNG {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func pick<T>(_ items: [T]) -> T { items[below(items.count)] }
}

/// Центры клавиш в ширинах обычной клавиши. Казахский ряд из 9 клавиш растянут на ширину 11; нижний ряд сдвинут Shift'ом.
let layout: [(letters: String, x: (Int) -> Double)] = [
    ("әіңғүұқөһ", { (Double($0) + 0.5) * 11 / 9 }),
    ("йцукенгшщзх", { Double($0) + 0.5 }),
    ("фывапролджэ", { Double($0) + 0.5 }),
    ("ячсмитьбю", { Double($0) + 1.5 }),
]
struct Key { let letter: Character, row: Int, x: Double }
let keys: [Key] = layout.enumerated().flatMap { row, line in line.letters.enumerated().map { Key(letter: $1, row: row, x: line.x($0)) } }
func horizontal(_ c: Character) -> [Character] {
    guard let key = keys.first(where: { $0.letter == c }) else { return [] }
    return keys.filter { $0.row == key.row && abs($0.x - key.x) > 0.01 && abs($0.x - key.x) < 1.3 }.map(\.letter)
}
func vertical(_ c: Character) -> [Character] {
    guard let key = keys.first(where: { $0.letter == c }) else { return [] }
    return keys.filter { abs($0.row - key.row) == 1 && abs($0.x - key.x) < 1.0 }.map(\.letter)
}
let lookalike: [Character: Character] = ["қ": "к", "ғ": "г", "ң": "н", "ә": "а", "ө": "о", "ү": "у", "ұ": "у", "і": "и", "һ": "х"]

// MARK: Опечатки

func typo(_ kind: String, _ word: String, _ rng: inout RNG) -> String? {
    var chars = Array(word)
    let n = chars.count
    switch kind {
    case "пропуск":
        chars.remove(at: rng.below(n))
    case "вставка":
        // Лишнее нажатие: повтор буквы или соседняя клавиша.
        let p = rng.below(n)
        let near = horizontal(chars[p]) + vertical(chars[p])
        chars.insert(rng.below(2) == 0 || near.isEmpty ? chars[p] : rng.pick(near), at: p)
    case "сосед по ряду", "сосед сверху/снизу":
        let p = rng.below(n)
        let near = kind == "сосед по ряду" ? horizontal(chars[p]) : vertical(chars[p])
        guard !near.isEmpty else { return nil }
        chars[p] = rng.pick(near)
    case "перестановка":
        let p = rng.below(n - 1)
        guard chars[p] != chars[p + 1] else { return nil }
        chars.swapAt(p, p + 1)
    case "русская буква вместо казахской":
        let p = chars.indices.filter { lookalike[chars[$0]] != nil }
        guard !p.isEmpty else { return nil }
        let i = rng.pick(p)
        chars[i] = lookalike[chars[i]]!
    default: return nil
    }
    let result = String(chars)
    return result == word ? nil : result
}

// MARK: Данные

let args = CommandLine.arguments
guard args.count >= 2, let index = WordIndex(url: URL(fileURLWithPath: args[1])) else { fatalError("t9_eval <words.bin> [seed]") }
var rng = RNG(state: UInt64(args.count > 2 ? Int(args[2]) ?? 1 : 1))
let perLanguage = 1500

// Кто за кем идёт в словаре: для настоящего предыдущего слова.
var predecessors: [Int: [Int]] = [:]
for i in 0..<index.count { for n in index.next(after: i) { predecessors[n, default: []].append(i) } }
func isLower(_ s: String) -> Bool { s == s.lowercased() }
func group(_ i: Int) -> String? {
    switch index.languages(i) { case .kazakh: "kk"; case .russian: "ru"; default: nil }
}
let usable = (0..<index.count).filter { isLower(index.word($0)) && group($0) != nil }
func frequent(_ lang: String) -> [Int] { usable.filter { group($0) == lang && index.frequency($0) >= 150 } }

struct Case { let lang: String, context: String, kind: String, before: String, expected: String? }

func previousWord(for target: Int, lang: String, context: String) -> String? {
    switch context {
    case "нет": return nil
    case "верный": // настоящий сосед по тексту
        let options = (predecessors[target] ?? []).filter { isLower(index.word($0)) && group($0) == lang }
        return options.max { index.frequency($0) < index.frequency($1) }.map(index.word)
    default: // чужой: частое слово того же языка, после которого это слово не идёт
        let pool = frequent(lang)
        for _ in 0..<20 { let p = rng.pick(pool); if !index.next(after: p).contains(target) { return index.word(p) } }
        return nil
    }
}

var typoCases: [Case] = [], rightCases: [Case] = []
let kinds = ["пропуск", "вставка", "сосед по ряду", "сосед сверху/снизу", "перестановка", "русская буква вместо казахской"]
for lang in ["kk", "ru"] {
    // Цели: частые слова, у которых есть настоящий предыдущий; опечатка должна быть не словом.
    var pool = frequent(lang).filter { index.word($0).count >= 4 && !(predecessors[$0] ?? []).isEmpty }
    var chosen: [Int] = []
    while chosen.count < perLanguage, !pool.isEmpty { chosen.append(pool.remove(at: rng.below(pool.count))) }
    for target in chosen {
        let word = index.word(target)
        for kind in kinds {
            guard let wrong = typo(kind, word, &rng), index.find(wrong) == nil, !index.isRare(wrong) else { continue }
            for context in ["верный", "чужой", "нет"] {
                let prev = previousWord(for: target, lang: lang, context: context)
                typoCases.append(Case(lang: lang, context: context, kind: kind, before: (prev.map { $0 + " " } ?? "") + wrong, expected: word))
            }
        }
    }
    // Верные слова словаря: частые и редкие.
    for (name, filter) in [("частые слова", { (f: Int) in f >= 150 }), ("редкие слова словаря", { (f: Int) in f < 90 })] {
        var pool = usable.filter { group($0) == lang && filter(index.frequency($0)) && index.word($0).count >= 2 }
        for _ in 0..<perLanguage where !pool.isEmpty {
            let target = pool.remove(at: rng.below(pool.count))
            for context in ["верный", "чужой", "нет"] {
                let prev = previousWord(for: target, lang: lang, context: context)
                rightCases.append(Case(lang: lang, context: context, kind: name, before: (prev.map { $0 + " " } ?? "") + index.word(target), expected: nil))
            }
        }
    }
}

// Верные слова, написанные вручную: имена, названия, заимствования, сокращения, английские. Написано Claude, не носителем языка.
let handwritten: [(String, String)] = [
    ("kk", """
    Айгерім Нұрлан Данияр Айдос Әлия Мадина Ерлан Асель Бауыржан Қайрат Динара Айжан Алмас Ержан Гүлнәр Жанар Сәуле Талғат Ұлан Қанат
    Астана Алматы Шымкент Қарағанды Ақтөбе Атырау Павлодар Семей Қостанай Түркістан Қазақстан Өзбекстан Қырғызстан Баянауыл Бурабай Шарын
    қазнұу қазақстандық қарағандылық алматылық нұр-сұлтан интернет смартфон инстаграм ватсап телеграм тикток вайбер ютуб гугл яндекс
    қалаларыңыздағылардың оқушыларымызбен келмегендіктен барамыз-ау білмегенім жазылмағандықтан көрсетілмеген қолжетімділік
    бро лол окей жоба сервер логин аккаунт пост сторис реклама кәсіпкер маркетплейс кэшбэк рассрочка каспи халық
    """),
    ("ru", """
    Иван Анастасия Дмитрий Екатерина Сергей Владимир Ольга Алексей Мария Артём Москва Петербург Новосибирск Казань Екатеринбург Россия
    лайфхак майнинг стартап дедлайн скриншот видеозвонок кешбэк подписчики хештег репост аккаунт интернет-магазин айфон андроид
    вотсап вацап телеграм телеграмм вайбер зум скайп инстаграм тикток ютуб яндекс сбербанк тинькофф озон вайлдберриз кофемашина самокат переговорка
    длинношеее непреднамеренный электроэнцефалограмма достопримечательность бесперебойный неудовлетворительно
    """),
    ("en", """
    hello world iPhone Keyboard thanks okay meeting deadline laptop WiFi Bluetooth OpenAI GitHub Telegram WhatsApp Instagram TikTok YouTube
    password email google search privacy update release build commit
    """),
    ("mix", """
    КазНУ ЕНУ ҚазҰУ ОАЭ США ТОО АО ИП БИН ИИН ЖСН СМС ПИН QR 5G iOS Wi-Fi
    """),
]
for (lang, list) in handwritten {
    for word in list.split(whereSeparator: \.isWhitespace).map(String.init) {
        for (context, prev) in [("верный", "мен"), ("нет", "")] {
            rightCases.append(Case(lang: lang, context: context, kind: "вручную: имена, названия, заимствования, сокращения",
                                   before: prev.isEmpty ? word : prev + " " + word, expected: nil))
        }
    }
}

// MARK: Запуск

func run(_ c: Case) -> String? {
    let suggester = Suggester(index: index)
    // Как в клавиатуре: после каждого дописанного слова вызывается learn, он и задаёт язык контекста.
    if let space = c.before.firstIndex(of: " ") { suggester.learn(String(c.before[..<space])) }
    return suggester.correction(before: c.before)
}

struct Tally { var fixed = 0, wrong = 0, missed = 0, spoiled = 0, restored = 0, total = 0 }
/// Слово без казахских букв, которое поправили только до них («соз» → «сөз»): в словаре такие слова — чаще чужие опечатки, а не верные.
func fold(_ s: String) -> String { String(s.lowercased().map { lookalike[$0] ?? $0 }) }
var table: [String: Tally] = [:]
let clock = ContinuousClock()
var times: [Double] = []
func measure(_ c: Case) -> String? {
    let start = clock.now
    let result = run(c)
    let d = clock.now - start
    times.append(Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)
    return result
}

for c in typoCases {
    let result = measure(c)
    for key in ["\(c.lang)|\(c.context)|\(c.kind)", "\(c.lang)|\(c.context)|все опечатки", "\(c.lang)|все|все опечатки", "все|все|все опечатки"] {
        table[key, default: Tally()].total += 1
        if result == c.expected { table[key]!.fixed += 1 } else if result != nil { table[key]!.wrong += 1 } else { table[key]!.missed += 1 }
    }
}
var spoiledExamples: [String: [String]] = [:]
for c in rightCases {
    let result = measure(c)
    let word = c.before.split(separator: " ").last.map(String.init) ?? c.before
    let isRestored = result.map { fold($0) == fold(word) } ?? false
    for key in ["\(c.lang)|\(c.context)|\(c.kind)", "\(c.lang)|все|все верные", "все|все|все верные"] {
        table[key, default: Tally()].total += 1
        guard let result else { continue }
        if isRestored { table[key]!.restored += 1; continue }
        table[key]!.spoiled += 1
        let group = "\(c.lang), \(c.kind.prefix(12))"
        if key.hasSuffix(c.kind), spoiledExamples[group, default: []].count < 14 { spoiledExamples[group, default: []].append("\(c.before) → \(result)") }
    }
}

func percent(_ a: Int, _ b: Int) -> String { b == 0 ? "–" : String(format: "%.1f%%", 100 * Double(a) / Double(b)) }
print("seed \(args.count > 2 ? args[2] : "1"), слов в словаре \(index.count), опечаток \(typoCases.count), верных слов \(rightCases.count)\n")
print("ОПЕЧАТКИ: исправлено верно / исправлено на другое слово / не исправлено")
for key in table.keys.sorted() where table[key]!.fixed + table[key]!.wrong + table[key]!.missed > 0 {
    let t = table[key]!
    print(key.replacingOccurrences(of: "|", with: " | ").padding(toLength: 62, withPad: " ", startingAt: 0),
          "всего \(t.total)".padding(toLength: 11, withPad: " ", startingAt: 0),
          "верно \(percent(t.fixed, t.total))".padding(toLength: 16, withPad: " ", startingAt: 0),
          "не то \(percent(t.wrong, t.total))".padding(toLength: 14, withPad: " ", startingAt: 0), "нет \(percent(t.missed, t.total))")
}
print("\nВЕРНЫЕ СЛОВА: испорчено (исправлено, хотя не нужно)")
for key in table.keys.sorted() where table[key]!.fixed + table[key]!.wrong + table[key]!.missed == 0 {
    let t = table[key]!
    print(key.replacingOccurrences(of: "|", with: " | ").padding(toLength: 62, withPad: " ", startingAt: 0),
          "всего \(t.total)".padding(toLength: 11, withPad: " ", startingAt: 0), "испорчено \(t.spoiled) (\(percent(t.spoiled, t.total))), ещё добавлены казахские буквы \(t.restored)")
}
for (lang, list) in spoiledExamples.sorted(by: { $0.key < $1.key }) { print("примеры порчи [\(lang)]: " + list.joined(separator: "; ")) }

times.sort()
let mean = times.reduce(0, +) / Double(times.count)
print(String(format: "\nВРЕМЯ correction(before:) на %d вызовах: среднее %.3f мс, медиана %.3f, 99%% %.3f, максимум %.3f", times.count, mean, times[times.count / 2], times[times.count * 99 / 100], times.last!))
var info = task_vm_info_data_t(), size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
_ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) } }
print(String(format: "ПАМЯТЬ: phys_footprint %.1f МБ, resident %.1f МБ (словарь отображён в память, файл %.1f МБ)",
             Double(info.phys_footprint) / 1_048_576, Double(info.resident_size) / 1_048_576,
             Double((try? FileManager.default.attributesOfItem(atPath: args[1])[.size] as? Int) ?? 0) / 1_048_576))
