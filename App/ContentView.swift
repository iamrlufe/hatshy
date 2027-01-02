import AVFAudio
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @AppStorage("didWelcome") private var didWelcome = false
    @State private var isSettingsShown = false
    @State private var path: [Record] = []
    /// Заставка показывается один раз за запуск: полная на самом первом, короткая на следующих.
    @State private var splash: LaunchSplash.Mode? = UserDefaults.standard.bool(forKey: "didWelcome") ? .repeated : .first

    var body: some View {
        ZStack {
            if didWelcome {
                NavigationStack(path: $path) {
                    FeedView(model: model, isSettingsShown: $isSettingsShown)
                        .navigationDestination(for: Record.self) { RecordView(model: model, record: $0).id($0.id) }
                }
                .accessibilityHidden(model.state != .idle)
            } else {
                WelcomeView(model: model) { splash = .wipe }
            }
            if model.state != .idle { SessionView(model: model).transition(.opacity) }
            // Если запись начали с клавиатуры, заставка не должна закрывать её экран.
            if let splash, model.state == .idle {
                LaunchSplash(mode: splash, onCovered: { didWelcome = true }, onFinish: { self.splash = nil })
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.state == .idle)
        .sheet(isPresented: $isSettingsShown) { SettingsView(model: model) }
        .errorAlert($model.error)
        .onChange(of: model.state) { old, _ in
            // Диктовку могли начать с клавиатуры, пока открыт другой экран.
            guard old == .idle else { return }
            path = []
            isSettingsShown = false
        }
        .onChange(of: model.opened) { _, record in
            guard let record else { return }
            path = [record]
            model.opened = nil
        }
    }
}

/// Идёт запись или расшифровка: весь экран занят текстом, который появляется на ходу.
private struct SessionView: View {
    let model: AppModel
    /// Экран открывается с микрофоном, как на главном, и на глазах становится «стопом».
    @State private var isStopShown = false

    var body: some View {
        VStack(spacing: 24) {
            switch model.state {
            case .recording(let since):
                Text(since, style: .timer).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Color.voice)
            case .transcribing(let progress):
                ProgressView(value: progress) { Text(progress > 0 ? tr("Расшифровываю…") : tr("Дописываю последние слова…")).shimmer() }
            case .idle: EmptyView()
            }
            if model.handoff != nil {
                Label("Вернись в свой чат кнопкой ◀ слева вверху и говори. Когда закончишь, нажми «Готово» на клавиатуре.",
                      systemImage: "keyboard")
                    .padding().frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.surface, in: .rect(cornerRadius: 16))
            }
            ScrollView {
                Group {
                    if model.live.isEmpty {
                        if case .transcribing = model.state { Skeleton().padding(.top, 8).transition(.opacity) }
                        else { Text("Говори: на казахском, русском или английском.").foregroundStyle(.secondary).transition(.opacity) }
                    } else { FadeInText(text: model.live).transition(.opacity) }
                }
                .motion(0.3, value: model.live.isEmpty)
                .font(.title2).lineSpacing(6).frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            if case .recording = model.state {
                VStack(spacing: 16) {
                    Bars(levels: model.levels).frame(height: 56).padding(.horizontal, 24)
                    RoundButton(title: "Остановить запись", icon: isStopShown ? "stop.fill" : "mic.fill", color: .flame) { Task { await model.toggleRecording() } }
                        // Подпись не занимает места: кнопка стоит там же, где микрофон на главном экране.
                        .overlay(alignment: .bottom) {
                            Text("Готово").font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true).offset(y: 22)
                        }
                }
            }
        }
        // Низ как у главного экрана (8), чтобы кнопка стояла на месте микрофона.
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.ink.ignoresSafeArea() }
        .task { try? await Task.sleep(for: .milliseconds(120)); isStopShown = true }
    }
}

struct RoundButton: View {
    let title: LocalizedStringKey
    let icon: String
    let color: Color
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack { Image(systemName: icon).id(icon).transition(Motion.grow) }
                .font(.title).foregroundStyle(isEnabled ? Color.onFlame : .secondary)
                .motion(0.29, value: icon)
                .frame(width: 76, height: 76).contentShape(.circle)
                .glass(.circle, tint: isEnabled ? color : nil)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
    }
}

/// Первый запуск: модель, микрофон и клавиатура на одном экране.
private struct WelcomeView: View {
    let model: AppModel
    let onFinish: () -> Void
    @State private var microphone = AVAudioApplication.shared.recordPermission
    @State private var isKeyboardAdded = KeyboardStatus.isAdded
    @State private var choice = ModelKind.recommended
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                header.frame(height: max(g.size.height * 0.2, 120))
                steps.overlay(alignment: .top) { WaveEdge().fill(Color.ink).frame(height: 26).offset(y: -25).allowsHitTesting(false) }
            }
        }
        .background { Color.ink.ignoresSafeArea() }
    }

    /// Шапка с волнами и знаком в левом верхнем углу, как на Android.
    private var header: some View {
        HStack(spacing: 8) {
            LogoMark(base: .white).frame(width: 34, height: 34)
            Text(LaunchSplash.word(Interface.shared.language)).font(.system(size: 24, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.white).padding(.horizontal, 24).padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .top) { WaveHeader().ignoresSafeArea(edges: .top) }
        .accessibilityElement(children: .ignore).accessibilityLabel(LaunchSplash.word(Interface.shared.language))
    }

    private var steps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Говори, а «Хатшы» запишет").font(.largeTitle.bold())
                Text("На казахском, русском и английском. Речь распознаётся на самом iPhone и никуда не отправляется.")
                    .foregroundStyle(.secondary).padding(.bottom, 8)

                step(1, "Выбери и скачай модель", isDone: model.store.isReady,
                     "Нужна один раз, дальше всё работает без интернета. Потом модель можно поменять в настройках.") {
                    ModelControls(store: model.store)
                    if !model.store.isDownloading {
                        ForEach(ModelKind.allCases.filter(\.isSupported)) { modelRow($0) }
                        Button("Скачать, \(choice.sizeText)") { download(choice) }.buttonStyle(GlassButtonStyle(isProminent: true))
                    }
                }
                step(2, "Разреши микрофон", isDone: microphone == .granted, "Чтобы записывать твою речь.") {
                    if microphone == .denied {
                        Button("Открыть настройки iOS") { KeyboardStatus.openSettings() }
                    } else {
                        Button("Разрешить") {
                            Task {
                                _ = await AVAudioApplication.requestRecordPermission()
                                microphone = AVAudioApplication.shared.recordPermission
                            }
                        }
                    }
                }
                step(3, "Включи клавиатуру", isDone: isKeyboardAdded,
                     "Чтобы диктовать прямо в чатах. В настройках открой «Клавиатуры», включи «Хатшы» и «Полный доступ». Можно и позже.") {
                    Button("Открыть настройки iOS") { KeyboardStatus.openSettings() }
                }
            }
            .buttonStyle(.bordered)
            .padding(24)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onFinish) { Text("Начать").frame(maxWidth: .infinity) }
                .buttonStyle(GlassButtonStyle(isProminent: true))
                .disabled(!model.store.isReady)
                .padding(.horizontal, 24).padding(.vertical, 8)
                // Сплошная подложка: иначе шаги, уходящие под кнопку, просвечивают сквозь неё.
                .background { Color.ink.ignoresSafeArea(edges: .bottom) }
                .overlay(alignment: .top) { Divider() }
        }
        .background { Color.ink }
        .onChange(of: scenePhase) {
            microphone = AVAudioApplication.shared.recordPermission
            isKeyboardAdded = KeyboardStatus.isAdded
        }
    }

    private func download(_ kind: ModelKind) { Task { await model.store.download(kind) } }

    private func modelRow(_ kind: ModelKind) -> some View {
        Button { choice = kind } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: choice == kind ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(choice == kind ? Color.accentColor : .secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(kind.title).foregroundStyle(Color.primary)
                        if kind == .recommended { Text("Советуем").font(.caption).foregroundStyle(Color.voice) }
                    }
                    Text("\(kind.sizeText). \(kind.summary)").font(.footnote).foregroundStyle(Color.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice == kind ? .isSelected : [])
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, isDone: Bool, _ text: LocalizedStringKey,
                      @ViewBuilder actions: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2).foregroundStyle(isDone ? Color.green : .accentColor)
                .accessibilityLabel(isDone ? tr("Готово") : tr("Шаг \(number)"))
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                if !isDone {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                    actions()
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(Color.surface, in: .rect(cornerRadius: 16))
    }
}

enum KeyboardStatus {
    /// iOS хранит список включённых клавиатур в общих настройках.
    static var isAdded: Bool {
        let added = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") ?? []
        return added.contains { $0.hasPrefix((Bundle.main.bundleIdentifier ?? "") + ".keyboard") }
    }

    static func openSettings() { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
}

extension View {
    func errorAlert(_ error: Binding<String?>) -> some View {
        alert("Ошибка", isPresented: .init(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}
