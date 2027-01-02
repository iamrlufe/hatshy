import UIKit

enum Key: Equatable {
    /// `alternate` вводится долгим нажатием.
    case text(String, alternate: String? = nil)
    case shift, delete, page, globe, space, enter

    var width: CGFloat {
        switch self {
        case .text, .shift, .delete: 1
        case .page, .globe: 1.3
        case .space: 4.6
        case .enter: 2
        }
    }
}

/// Клавиши. Касания разбираются здесь, а не в кнопках: при быстром наборе двумя пальцами
/// следующая клавиша нажимается раньше, чем отпущена предыдущая.
final class KeyGrid: UIView {
    enum Shift { case off, on, locked }

    /// Место над верхним рядом: всплывающая буква верхнего ряда целиком остаётся в пределах расширения.
    static let topInset: CGFloat = 8
    private static let popupHeight: CGFloat = 54

    var onKey: (Key, String) -> Void = { _, _ in }
    var shift = Shift.off { didSet { if shift != oldValue { refreshLabels() } } }
    var isSymbols = false { didSet { if isSymbols != oldValue { rebuild() } } }
    var hasGlobe = false { didSet { if hasGlobe != oldValue { rebuild() } } }
    var returnKey = UIReturnKeyType.default { didSet { if returnKey != oldValue { refreshLabels() } } }

    /// Вероятность следующей буквы: помогает при касании на границе клавиш.
    var likely: [Character: Double] = [:]

    private var rows: [[KeyView]] = []
    private var picker = KeyPicker(targets: [])
    private var presses: [UITouch: KeyView] = [:]
    private var order: [UITouch] = []
    private var holdTimer: Timer?
    private var repeatTimer: Timer?
    private var lastShiftTap = Date.distantPast
    private let popup = UILabel()
    private lazy var haptic = UIImpactFeedbackGenerator(style: .light, view: self)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .touchable
        popup.textAlignment = .center
        popup.font = .systemFont(ofSize: 40)
        popup.layer.cornerRadius = 12
        popup.layer.shadowOpacity = 0.3
        popup.layer.shadowRadius = 4
        popup.layer.shadowOffset = CGSize(width: 0, height: 1)
        popup.isHidden = true
        popup.isAccessibilityElement = false
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Раскладка

    private static func keys(_ letters: String, _ alternates: [Character: String] = [:]) -> [Key] {
        letters.map { .text(String($0), alternate: alternates[$0]) }
    }

    private var layout: [[Key]] {
        let globe: [Key] = hasGlobe ? [.globe] : []
        let bottom: [Key] = [.page] + globe + [.text(",", alternate: "!"), .space, .text(".", alternate: "?"), .enter]
        if isSymbols {
            return [
                Self.keys("1234567890"),
                Self.keys("-/:;()₸&@\"", ["-": "—", "/": "\\", "(": "<", ")": ">", "₸": "$", "&": "|", "\"": "„"]),
                Self.keys("[]{}#%^*+=", ["#": "~", "*": "•", "=": "≈"]),
                Self.keys("?!'№_«»…", ["№": "€", "'": "`"]) + [.delete],
                bottom,
            ]
        }
        return [
            Self.keys("әіңғүұқөһ"),
            Self.keys("йцукенгшщзх", ["е": "ё"]),
            Self.keys("фывапролджэ"),
            [.shift] + Self.keys("ячсмитьбю", ["ь": "ъ"]) + [.delete],
            bottom,
        ]
    }

    private func rebuild() {
        cancelTouches()
        subviews.forEach { $0.removeFromSuperview() }
        rows = layout.map { $0.map { key in
            let view = KeyView(key: key)
            view.activate = { [weak self, weak view] in
                guard let view else { return }
                self?.commit(view)
            }
            addSubview(view)
            return view
        } }
        addSubview(popup)
        refreshLabels()
        setNeedsLayout()
    }

    private func refreshLabels() {
        for view in rows.joined() { view.refresh(shift: shift, isSymbols: isSymbols, returnKey: returnKey) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rowHeight = (bounds.height - Self.topInset) / CGFloat(rows.count)
        // Ширина обычной клавиши — по самому длинному ряду, чтобы буквы стояли ровно.
        let unit = (bounds.width - 6) / 11
        for (index, row) in rows.enumerated() {
            let total = row.reduce(0) { $0 + $1.key.width }
            let isStretched = index >= 3 || isSymbols || total < 11
            let width = isStretched ? (bounds.width - 6) / total : unit
            // Короткий ряд букв (казахский): зона нажатия на всю ячейку, а видимая клавиша — как у остальных.
            let isShortLetters = isStretched && !isSymbols && index < 3
            var x: CGFloat = 3
            for view in row {
                view.capWidth = isShortLetters ? view.key.width * unit : nil
                view.frame = CGRect(x: x, y: Self.topInset + CGFloat(index) * rowHeight, width: view.key.width * width, height: rowHeight)
                x += view.frame.width
            }
        }
        picker = KeyPicker(targets: rows.joined().map { view in
            // Слова в словаре строчные, раскладка тоже.
            if case .text(let text, _) = view.key, let letter = text.first, letter.isLetter { .init(frame: view.frame, letter: letter) }
            else { .init(frame: view.frame, letter: nil) }
        })
    }

    // MARK: Касания

    func feedback(_ key: Key) {
        let sound: Feedback.Sound = switch key {
        case .text: .letter
        case .delete: .delete
        default: .modifier
        }
        Feedback.play(sound, haptic: haptic)
    }

    private func key(at point: CGPoint, likely: [Character: Double]) -> KeyView? {
        picker.pick(point, likely: likely).map { Array(rows.joined())[$0] }
    }

    private func hasLeft(_ view: KeyView, _ point: CGPoint) -> Bool {
        rows.joined().enumerated().first { $0.element === view }.map { picker.hasLeft($0.offset, point) } ?? true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            for earlier in order { finish(earlier) }
            guard let view = key(at: touch.location(in: self), likely: likely) else { continue }
            feedback(view.key)
            switch view.key {
            case .shift: tapShift()
            case .delete:
                press(touch, view)
                commit(view)
                startRepeating(view)
            default: press(touch, view)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let old = presses[touch], case .text = old.key, hasLeft(old, touch.location(in: self)),
                  let new = key(at: touch.location(in: self), likely: [:]),
                  new !== old, case .text = new.key else { continue }
            old.isPressed = false
            press(touch, new)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { touches.forEach(finish) }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelTouches() }

    private func press(_ touch: UITouch, _ view: KeyView) {
        if presses.updateValue(view, forKey: touch) == nil { order.append(touch) }
        view.isPressed = true
        holdTimer?.invalidate()
        guard case .text(_, let alternate) = view.key else { return }
        showPopup(view.output(shift), over: view)
        guard let alternate else { return }
        holdTimer = .scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.presses[touch] === view else { return }
                view.isAlternate = true
                self.showPopup(alternate, over: view)
            }
        }
    }

    private func finish(_ touch: UITouch) {
        order.removeAll { $0 == touch }
        guard let view = presses.removeValue(forKey: touch) else { return }
        if view.key != .delete { commit(view) }
        release(view)
    }

    private func release(_ view: KeyView) {
        view.isPressed = false
        view.isAlternate = false
        holdTimer?.invalidate()
        repeatTimer?.invalidate()
        popup.isHidden = true
    }

    func cancelTouches() {
        presses.values.forEach(release)
        presses = [:]
        order = []
    }

    private func commit(_ view: KeyView) {
        if view.key == .shift { return tapShift() }
        onKey(view.key, view.output(shift))
    }

    private func tapShift() {
        let isDouble = Date.now.timeIntervalSince(lastShiftTap) < 0.35
        lastShiftTap = .now
        shift = isDouble ? .locked : shift == .off ? .on : .off
    }

    private func startRepeating(_ view: KeyView) {
        repeatTimer?.invalidate()
        repeatTimer = .scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeatTimer = .scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.feedback(view.key)
                        self?.commit(view)
                    }
                }
            }
        }
    }

    private func showPopup(_ text: String, over view: KeyView) {
        let width = max(view.frame.width + 28, 56)
        popup.text = text
        // Фон на слое: скругление работает и без masksToBounds, который съел бы тень.
        popup.layer.backgroundColor = UIColor.keyLight.resolvedColor(with: traitCollection).cgColor
        popup.frame = CGRect(x: min(max(view.frame.midX - width / 2, 2), bounds.width - width - 2),
                             y: view.frame.minY - Self.popupHeight, width: width, height: Self.popupHeight)
        popup.isHidden = false
    }
}

final class KeyView: UIView {
    let key: Key
    var activate: () -> Void = {}
    var isAlternate = false
    /// Ширина видимой клавиши, если она уже ячейки; нажимается ячейка целиком.
    var capWidth: CGFloat? { didSet { if capWidth != oldValue { setNeedsLayout() } } }
    var isPressed = false { didSet { refreshColor() } }
    private var isHighlighted = false
    private let cap = UIView()
    private let label = UILabel()
    private let icon = UIImageView()
    private let hint = UILabel()

    init(key: Key) {
        self.key = key
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        cap.layer.cornerRadius = 6
        cap.layer.shadowOffset = CGSize(width: 0, height: 1)
        cap.layer.shadowOpacity = 0.25
        cap.layer.shadowRadius = 0
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        icon.contentMode = .center
        icon.tintColor = .label
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabel
        hint.textAlignment = .right
        addSubview(cap)
        [label, icon, hint].forEach(cap.addSubview)
        if case .text(_, let alternate) = key { hint.text = alternate }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool { activate(); return true }

    func output(_ shift: KeyGrid.Shift) -> String {
        guard case .text(let text, let alternate) = key else { return "" }
        let value = isAlternate ? alternate ?? text : text
        return shift == .off ? value : value.uppercased()
    }

    func refresh(shift: KeyGrid.Shift, isSymbols: Bool, returnKey: UIReturnKeyType) {
        label.font = .systemFont(ofSize: 23)
        switch key {
        case .text:
            label.text = output(shift)
            accessibilityLabel = output(shift)
        case .shift:
            isHighlighted = shift != .off
            set(shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift", tr("Заглавные"))
        case .delete: set("delete.left", tr("Удалить"))
        case .globe: set("globe", tr("Следующая клавиатура"))
        case .page:
            label.font = .systemFont(ofSize: 16)
            label.text = isSymbols ? "АӘБ" : "123"
            accessibilityLabel = isSymbols ? tr("Буквы") : tr("Цифры и знаки")
        case .space:
            label.font = .systemFont(ofSize: 16)
            label.text = "Қазақша"
            accessibilityLabel = tr("Пробел")
        case .enter:
            switch returnKey {
            case .search, .google, .yahoo: set("magnifyingglass", tr("Найти"))
            case .send: set("arrow.up", tr("Отправить"))
            case .go, .join, .route: set("arrow.right", tr("Перейти"))
            case .next, .continue: set("arrow.right.to.line", tr("Далее"))
            case .done: set("checkmark", tr("Готово"))
            default: set("return", tr("Ввод"))
            }
        }
        refreshColor()
    }

    private func set(_ symbol: String, _ title: String) {
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
        accessibilityLabel = title
    }

    private func refreshColor() {
        let isLight = switch key { case .text, .space: true; default: isHighlighted }
        // Буква видна во всплывающей подсказке, остальные клавиши темнеют сами.
        cap.backgroundColor = isLight != isPressed ? .keyLight : .keyDark
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        cap.frame = bounds.insetBy(dx: 2.5, dy: 4)
        if let capWidth, capWidth - 5 < cap.frame.width {
            cap.frame = CGRect(x: (bounds.width - (capWidth - 5)) / 2, y: cap.frame.minY, width: capWidth - 5, height: cap.frame.height)
        }
        label.frame = cap.bounds.insetBy(dx: 1, dy: 0)
        icon.frame = cap.bounds
        hint.frame = CGRect(x: 0, y: 1, width: cap.bounds.width - 3, height: 12)
    }
}

extension UIColor {
    /// На глаз прозрачный. Касания полностью прозрачных мест iOS клавиатуре не передаёт, и промежутки между клавишами не нажимались.
    static let touchable = UIColor(white: 0.5, alpha: 0.02)
    static let keyLight = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white }
    static let keyDark = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.68, green: 0.7, blue: 0.74, alpha: 1) }
}
