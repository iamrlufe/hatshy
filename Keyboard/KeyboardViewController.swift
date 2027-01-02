import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    private let model = KeyboardModel()
    private let typing = Typing()
    private let grid = KeyGrid()
    private var timer: Timer?
    private var height: NSLayoutConstraint?

    override func loadView() { inputView = UIInputView(frame: .zero, inputViewStyle: .keyboard) }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.controller = self
        typing.controller = self
        typing.grid = grid
        model.onInsert = { [typing] in typing.refresh() }
        grid.onKey = { [typing] in typing.press($0, $1) }
        let host = UIHostingController(rootView: StripView(model: model, typing: typing))
        host.view.backgroundColor = .touchable
        host.sizingOptions = []
        host.safeAreaRegions = []
        addChild(host)
        // Клавиши поверх полосы: увеличенная буква верхнего ряда заходит на неё.
        for part in [host.view!, grid] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        let height = grid.heightAnchor.constraint(equalToConstant: 0)
        height.priority = .init(999)
        self.height = height
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.heightAnchor.constraint(equalToConstant: 46),
            grid.topAnchor.constraint(equalTo: host.view.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            height,
        ])
        host.didMove(toParent: self)
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _) in self.updateHeight() }
        updateHeight()
    }

    private func updateHeight() { height?.constant = traitCollection.verticalSizeClass == .compact ? 165 : 260 }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        grid.hasGlobe = needsInputModeSwitchKey
        // Системные жесты придерживают касания у краёв экрана, и крайние буквы печатались с опозданием.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        grid.isSymbols = textDocumentProxy.keyboardType == .numbersAndPunctuation
        if hasFullAccess { Handoff.shared?.purgeExpired() }
        typing.forgetIfAsked()
        typing.refresh()
        refresh()
        timer = .scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        Interface.shared.reload()
        model.refresh()
        // Пока вставляется диктовка, набор спутал бы, какой текст поправлять.
        if model.isBusy, grid.isUserInteractionEnabled { grid.cancelTouches() }
        grid.isUserInteractionEnabled = !model.isBusy
        grid.alpha = model.isBusy ? 0.4 : 1
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        typing.refresh()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        typing.refresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        grid.cancelTouches()
        typing.save()
    }
}

@Observable
final class KeyboardModel {
    enum State: Equatable {
        case noAccess
        /// Микрофон не наготове (не включали или вышли 15 минут). Включить его можно только в самом приложении,
        /// а открывать другие приложения из клавиатуры нельзя (правило App Review 4.4.1): показываем подсказку.
        case ready
        /// Микрофон уже включён, можно диктовать на месте.
        case standby
        case starting
        case recording(since: Date)
        case stopping
        case transcribing
        case text(String)
        case failed(String)
    }

    private(set) var state = State.noAccess
    @ObservationIgnored weak var controller: UIInputViewController?
    /// О тексте, вставленном самой клавиатурой, iOS не сообщает.
    @ObservationIgnored var onInsert: () -> Void = {}
    @ObservationIgnored private var stopRequested: UUID?
    @ObservationIgnored private var startRequested: (id: UUID, at: Date)?
    @ObservationIgnored private var origin: DictationCursor?

    /// Идёт диктовка, текст вставляется сам.
    var isBusy: Bool {
        switch state {
        case .starting, .recording, .stopping, .transcribing: true
        default: false
        }
    }

    func refresh() {
        let new = nextState()
        if new != state { state = new }
    }

    private func nextState() -> State {
        guard controller?.hasFullAccess == true, let handoff = Handoff.shared,
              let request = try? handoff.currentRequest() else { return .noAccess }
        guard let status = handoff.status, status.request == request else {
            // Приложение не ответило за 3 с: предлагаем открыть его.
            if let startRequested, startRequested.id == request, Date.now.timeIntervalSince(startRequested.at) < Handoff.startTimeout { return .starting }
            return handoff.isStandingBy() ? .standby : .ready
        }
        if status.isStalled() { return .failed(tr("Приложение не отвечает. Проверь запись в «Хатшы».")) }
        switch status.phase {
        case .recording:
            apply(status)
            return stopRequested == request ? .stopping : .recording(since: status.startedAt)
        case .transcribing:
            apply(status)
            return .transcribing
        case .failed: return .failed(status.text)
        case .done:
            if status.canAutoInsert(), apply(status) { return finish() }
            // Кнопка вставляет только то, чего в поле ещё нет.
            let rest = rest(of: status)
            return rest.isEmpty ? finish() : .text(rest)
        }
    }

    private func cursor(_ proxy: any UITextDocumentProxy, request: UUID) -> DictationCursor? {
        DictationCursor(request: request, document: proxy.documentIdentifier,
                        before: proxy.documentContextBeforeInput, after: proxy.documentContextAfterInput,
                        selected: proxy.selectedText, hasText: proxy.hasText)
    }

    private func rest(of status: Handoff.Status) -> String {
        guard let progress = Handoff.shared?.progress, progress.request == status.request,
              let proxy = controller?.textDocumentProxy else { return status.text }
        return progress.rest(of: status.text, in: (proxy.documentContextBeforeInput ?? "") + (proxy.documentContextAfterInput ?? ""),
                             document: proxy.documentIdentifier, hasText: proxy.hasText)
    }

    /// Привязку даёт только нажатие на микрофон.
    func prepare(_ request: UUID) {
        origin = controller.flatMap { cursor($0.textDocumentProxy, request: request) }
        Handoff.shared?.progress = origin.map { .init(request: $0.request, document: $0.document) }
    }

    func start() {
        guard let handoff = Handoff.shared, let request = try? handoff.currentRequest() else { return }
        prepare(request)
        let now = Date.now
        do { try handoff.requestStart(request, now: now) }
        catch { state = .failed(error.localizedDescription); return }
        startRequested = (request, now)
        refresh()
    }

    func turnOffMicrophone() {
        do { try Handoff.shared?.requestOff() }
        catch { state = .failed(error.localizedDescription) }
    }

    func stop() {
        guard let handoff = Handoff.shared, let request = try? handoff.currentRequest() else { return }
        do { try handoff.requestStop(request) }
        catch { return } // Оставляем кнопку «Готово» доступной для повтора.
        stopRequested = request
        refresh()
    }

    func insert(_ text: String) {
        guard let proxy = controller?.textDocumentProxy else { return }
        let space = proxy.selectedText?.isEmpty != false && proxy.documentContextBeforeInput?.last?.isWhitespace == false
        proxy.insertText((space ? " " : "") + text)
        onInsert()
        reset()
    }

    @discardableResult
    private func apply(_ status: Handoff.Status) -> Bool {
        guard let proxy = controller?.textDocumentProxy, let handoff = Handoff.shared, var progress = handoff.progress,
              progress.request == status.request, progress.document == proxy.documentIdentifier,
              let current = cursor(proxy, request: status.request) else { return false }
        if origin == nil { origin = DictationCursor(resuming: progress, at: current) }
        // Не совпало — ничего не трогаем. Чат мог на миг не отдать текст, поэтому через 0,3 с проверяем снова.
        guard let origin, let patch = TextPatch(start: origin, current: current, inserted: progress.text, target: status.text)
        else { return false }
        guard !status.text.isEmpty, status.text != progress.text else { return true }
        for _ in 0..<patch.delete { proxy.deleteBackward() }
        if !patch.insert.isEmpty { proxy.insertText(patch.insert) }
        progress.text = status.text
        handoff.progress = progress
        onInsert()
        return true
    }

    func reset() {
        origin = nil
        Handoff.shared?.finish()
        refresh()
    }

    private func finish() -> State {
        origin = nil
        Handoff.shared?.finish()
        return Handoff.shared?.isStandingBy() == true ? .standby : .ready
    }
}

/// Полоса над клавишами: подсказки и микрофон, а во время диктовки — её ход.
struct StripView: View {
    let model: KeyboardModel
    let typing: Typing
    @State private var isAccessHelpShown = false
    @State private var isStandbyHelpShown = false

    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 6)
            .glassControls()
            .environment(\.locale, Interface.shared.language.locale)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            // Микрофон и «Готово» сменяют друг друга короткой заменой; подсказки и сообщения без неё.
            .motion(0.29, value: model.state)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .noAccess where isAccessHelpShown:
            message(tr("Без «Полного доступа» нет диктовки и виброотклика. Настройки → Приложения → Хатшы → Клавиатуры.")) {
                Button("Понятно") { isAccessHelpShown = false }
            }
        case .noAccess:
            suggestions { Button { isAccessHelpShown = true } label: { microphone(Color(.systemGray3)) } }
        case .ready where isStandbyHelpShown:
            message(tr("В «Хатшы» нажми значок клавиатуры и выбери «Включить микрофон».")) {
                Button("Понятно") { isStandbyHelpShown = false }
            }
        case .ready:
            suggestions { Button { isStandbyHelpShown = true } label: { microphone(Color(.systemGray3)) } }
        case .standby:
            suggestions {
                Button { model.turnOffMicrophone() } label: {
                    Image(systemName: "mic.slash").foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(.rect).glass(.circle)
                }
                .accessibilityLabel("Выключить микрофон")
                Button { model.start() } label: { microphone(.flame) }.transition(swap)
            }
        case .starting:
            // Капсула остаётся на месте микрофона, чтобы между ним и «Готово» не было пустой полосы.
            HStack { Spacer(); ProgressView().tint(Color.onFlame).frame(width: 52, height: 38).glass(tint: .flame, interactive: false).transition(swap) }
        case .recording(let since):
            HStack {
                Image(systemName: "waveform").foregroundStyle(Color(.voice)).accessibilityHidden(true)
                Text(since, style: .timer).monospacedDigit().foregroundStyle(Color(.voice))
                Spacer()
                Button { model.stop() } label: {
                    Label("Готово", systemImage: "stop.fill").font(.body.weight(.semibold)).foregroundStyle(Color.onFlame)
                        .padding(.horizontal, 22).frame(height: 40).glass(tint: .flame).frame(minHeight: 44).contentShape(.capsule)
                }
                .transition(swap)
            }
            .padding(.horizontal, 6)
        case .stopping, .transcribing:
            HStack { ProgressView(); Text("Расшифровываю…").foregroundStyle(.secondary).shimmer() }
        case .text(let text):
            message(text) {
                Button("Вставить") { model.insert(text) }
                Button("Убрать", systemImage: "xmark") { model.reset() }.labelStyle(.iconOnly)
            }
        case .failed(let text):
            message(text) { Button("Понятно") { model.reset() } }.shake(on: text)
        }
    }

    private var swap: AnyTransition { Motion.grow }

    private func suggestions(@ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 7) {
            if typing.suggestions.isEmpty {
                Spacer()
            } else {
                HStack(spacing: 2) {
                    ForEach(Array(typing.suggestions.enumerated()), id: \.offset) { index, suggestion in
                        if index > 0 { Divider().frame(height: 22) }
                        Button { typing.choose(suggestion) } label: {
                            Text(title(suggestion)).lineLimit(1).minimumScaleFactor(0.6)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .fontWeight(isAutomatic(suggestion) ? .semibold : .regular)
                                .contentShape(.rect)
                        }
                        .accessibilityHint(isAutomatic(suggestion) ? tr("Подставится по пробелу") : "")
                        .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 6)
                .glass(.capsule, interactive: false)
            }
            trailing()
        }
        .buttonStyle(.plain)
    }

    private func isAutomatic(_ suggestion: Suggester.Suggestion) -> Bool {
        typing.correction.map(Suggester.Suggestion.word) == suggestion
    }

    private func title(_ suggestion: Suggester.Suggestion) -> String {
        if case .typed(let text) = suggestion { "«\(text)»" } else { suggestion.text }
    }

    private func message(_ text: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack {
            Text(text).font(.caption).lineLimit(2).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
            buttons().buttonStyle(.bordered).controlSize(.small)
        }
    }

    private func microphone(_ color: Color) -> some View {
        Image(systemName: "mic.fill").font(.body.weight(.semibold)).foregroundStyle(Color.onFlame)
            .frame(width: 52, height: 40).glass(tint: color).frame(minHeight: 44).contentShape(.rect)
            .accessibilityLabel("Диктовать")
    }
}
