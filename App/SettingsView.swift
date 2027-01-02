import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @AppStorage(Theme.key) private var theme = Theme.auto
    @State private var error: String?
    private let interface = Interface.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { ModelSettings(model: model) } label: {
                        LabeledContent { Text(model.store.isReady ? model.store.selected.title : tr("Не скачана")) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Label("Модель", systemImage: "waveform").font(.headline)
                                if model.store.isReady {
                                    Label("Без интернета", systemImage: "checkmark.shield")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    Text(model.store.selected.sizeText).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    NavigationLink { KeyboardSettingsView() } label: {
                        LabeledContent { Text(KeyboardStatus.isAdded ? tr("Включена") : tr("Выключена")) } label: {
                            Label("Клавиатура", systemImage: "keyboard")
                        }
                    }
                }
                Section {
                    Picker(selection: $model.standbyMinutes) {
                        Text("5 минут").tag(5)
                        Text("15 минут").tag(15)
                        Text("1 час").tag(60)
                    } label: { Label("Микрофон наготове", systemImage: "mic") }
                } footer: {
                    Text("Включи микрофон в «Хатшы» один раз, и он ждёт диктовку с клавиатуры в чатах. Батарея садится быстрее.")
                }
                Section {
                    Picker(selection: Binding(get: { interface.language }, set: { interface.select($0) })) {
                        ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                    } label: { Label("Язык приложения", systemImage: "globe") }
                } footer: {
                    Text("Меняет язык приложения и клавиатуры. Язык распознавания речи и раскладка клавиатуры выбираются отдельно.")
                }
                Section {
                    Picker(selection: $theme) {
                        ForEach(Theme.allCases, id: \.self) { Text($0.title) }
                    } label: { Label("Тема", systemImage: "circle.lefthalf.filled") }
                } footer: {
                    Text("Вместе с темой меняется значок приложения. «Авто» — как в iOS.")
                }
                Section {
                    NavigationLink { AboutView(stats: model.stats) } label: { Label("О приложении", systemImage: "info.circle") }
                }
            }
            .navigationTitle(tr("Настройки"))
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(Color.ink)
            .onChange(of: theme) {
                Task {
                    do { try await theme.applyIcon() } catch { self.error = tr("Не удалось сменить значок: \(error.localizedDescription)") }
                }
            }
            .errorAlert($error)
        }
    }
}

private struct ModelSettings: View {
    let model: AppModel
    @State private var language = SpeechLanguage.selected
    @State private var deleting: ModelKind?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                ForEach(ModelKind.allCases) { row($0) }
                ModelControls(store: model.store)
            } footer: {
                Text(tr("Все понимают казахский, русский и английский без интернета. Скачиваются по Wi-Fi.")
                     + (ModelKind.eight.isSupported ? "" : " " + tr("Для 8 бит на этом iPhone не хватит памяти.")))
            }
            if model.store.selected == .light, model.store.isReady {
                Section {
                    Picker("Язык речи", selection: $language) {
                        ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: language) { SpeechLanguage.selected = language }
                } footer: {
                    Text("«Авто» определяет язык каждые несколько секунд, на паузах. Если смешиваешь казахский с русским в одной фразе, выбери «Казахский».")
                }
            }
            let installed = ModelKind.allCases.filter(model.store.installed.contains)
            if !installed.isEmpty {
                Section("Освободить место") {
                    ForEach(installed) { kind in
                        Button("Удалить модель \(kind.title)", role: .destructive) { deleting = kind }.disabled(model.state != .idle)
                    }
                }
            }
        }
        .navigationTitle(tr("Модель"))
        .confirmationDialog(model.store.installed.count > 1
                                ? tr("Останется другая модель, диктовка продолжит работать.")
                                : tr("Диктовка перестанет работать, пока не скачаешь модель снова. Набор и подсказки останутся."),
                            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
                            titleVisibility: .visible, presenting: deleting) { kind in
            Button("Удалить модель \(kind.title)", role: .destructive) {
                Task { do { try await model.deleteModel(kind) } catch { self.error = error.localizedDescription } }
            }
        }
        .errorAlert($error)
    }

    private func row(_ kind: ModelKind) -> some View {
        let store = model.store
        let isInstalled = store.installed.contains(kind)
        return Button {
            Task { if isInstalled { await model.selectModel(kind) } else { await store.download(kind) } }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(kind.title).foregroundStyle(Color.primary)
                        if kind == .recommended {
                            Text("Советуем").font(.caption).foregroundStyle(Color.voice)
                        }
                    }
                    Text("\(kind.sizeText). \(kind.summary)").font(.footnote).foregroundStyle(Color.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer()
                if isInstalled {
                    if store.selected == kind { Image(systemName: "checkmark").fontWeight(.semibold) }
                } else if store.downloading != kind {
                    Text("Скачать")
                }
            }
        }
        .accessibilityAddTraits(isInstalled && store.selected == kind ? .isSelected : [])
        .disabled(isInstalled ? model.state != .idle : store.isDownloading || !kind.isSupported)
    }
}

struct KeyboardSettingsView: View {
    @AppStorage(KeyboardSettings.sound, store: KeyboardSettings.store) private var hasSound = true
    @AppStorage(KeyboardSettings.haptic, store: KeyboardSettings.store) private var hasHaptic = true
    @AppStorage(KeyboardSettings.autocorrection, store: KeyboardSettings.store) private var hasAutocorrection = true
    @State private var isAdded = KeyboardStatus.isAdded
    @State private var isForgetShown = false
    @State private var isForgotten = false
    @State private var sample = ""
    @State private var error: String?
    @State private var haptic = UIImpactFeedbackGenerator(style: .light)
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            Section {
                if isAdded {
                    TextField("Попробуй здесь", text: $sample, axis: .vertical)
                } else {
                    Button("Включить клавиатуру") { KeyboardStatus.openSettings() }
                }
            } footer: {
                Text(isAdded ? tr("Чтобы выбрать «Хатшы», удерживай глобус. Без «Полного доступа» не работают диктовка с клавиатуры и виброотклик, а звук клавиш может пропасть. Обычная печать, подсказки и автокоррекция работают. Включить: Настройки → Приложения → Хатшы → Клавиатуры.")
                             : tr("В настройках «Хатшы» открой «Клавиатуры», включи «Хатшы» и «Полный доступ»."))
            }
            Section {
                Toggle("Автокоррекция", isOn: $hasAutocorrection)
            } footer: {
                Text("Исправляет слово после пробела: «калай» → «қалай». Чтобы вернуть своё, сразу нажми «удалить».")
            }
            Section {
                Toggle("Звук", isOn: $hasSound)
                Toggle("Виброотклик", isOn: $hasHaptic)
            } footer: {
                Text("В беззвучном режиме iPhone щелчков не слышно.")
            }
            .onChange(of: hasSound) { if hasSound { Feedback.click() } }
            .onChange(of: hasHaptic) { if hasHaptic { haptic.impactOccurred() } }
            Section {
                Button("Забыть мои слова", role: .destructive) { isForgetShown = true }.disabled(isForgotten)
            } footer: {
                Text(isForgotten ? tr("Слова сотрутся, когда ты в следующий раз откроешь клавиатуру.")
                                 : tr("Клавиатура запоминает слова, которые ты печатаешь. Они хранятся только на этом iPhone."))
            }
        }
        .navigationTitle(tr("Клавиатура"))
        .onChange(of: scenePhase) { isAdded = KeyboardStatus.isAdded }
        .confirmationDialog("Клавиатура забудет слова, которые запомнила, пока ты печатал. Вернуть их нельзя.",
                            isPresented: $isForgetShown, titleVisibility: .visible) {
            Button("Забыть мои слова", role: .destructive) {
                do {
                    guard let shared = Handoff.shared else { throw CocoaError(.fileWriteNoPermission) }
                    try shared.forgetWords()
                    isForgotten = true
                } catch { self.error = error.localizedDescription }
            }
        }
        .errorAlert($error)
    }
}

private struct AboutView: View {
    let stats: String?

    var body: some View {
        Form {
            Section {
                Link("Исходный код на GitHub", destination: URL(string: "https://github.com/iamrlufe/hatshy")!)
            } footer: {
                Text("Код приложения открыт, лицензия MIT.")
            }
            Section {
                NavigationLink("Политика конфиденциальности") { PrivacyView() }
            }
            Section {
                link("GigaAM Multilingual v2", "MIT", "https://huggingface.co/iamrlufe/GigaAM-Multilingual-v2-sherpa-onnx")
                link("tinyasr", "Apache 2.0", "https://github.com/dkaraush/tinyasr")
                link("sherpa-onnx", "Apache 2.0", "https://github.com/k2-fsa/sherpa-onnx")
                link("ONNX Runtime", "MIT", "https://github.com/microsoft/onnxruntime")
                link("Silero VAD", "MIT", "https://github.com/snakers4/silero-vad")
                link("HeliBoard", "CC BY 4.0", "https://codeberg.org/Helium314/aosp-dictionaries")
                link("FrequencyWords", "CC BY-SA 4.0", "https://github.com/hermitdave/FrequencyWords")
            } header: {
                Text("Модели, движки и словари")
            } footer: {
                Text("Подсказки собраны из списков HeliBoard (Leipzig Corpora Collection) и FrequencyWords (Hermit Dave, OpenSubtitles). Списки объединены и дополнены; итоговый словарь — CC BY-SA 4.0.")
            }
            Section { NavigationLink("Тексты лицензий") { LicensesView() } }
            if let stats { Section("Последняя расшифровка") { Text(stats).font(.footnote).foregroundStyle(.secondary) } }
        }
        .navigationTitle(tr("О приложении"))
    }

    private func link(_ name: String, _ license: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) { LabeledContent(name, value: license) }
    }
}

/// Тот же `PRIVACY.md`, что опубликован на GitHub и указан в App Store Connect. Показан раздел на языке интерфейса.
private struct PrivacyView: View {
    private let text = Bundle.main.url(forResource: "PRIVACY", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(PrivacyText.paragraphs(in: text, for: Interface.shared.language).enumerated()), id: \.offset) { _, paragraph in
                    if paragraph.hasPrefix("#") {
                        Text(paragraph.drop { $0 == "#" || $0 == " " }).font(.headline)
                    } else {
                        Text(LocalizedStringKey(paragraph))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(tr("Конфиденциальность"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// В `PRIVACY.md` три раздела через `---`: казахский, русский, английский. Первый начинается с общего заголовка.
nonisolated enum PrivacyText {
    static func paragraphs(in text: String, for language: AppLanguage) -> [String] {
        let sections = text.components(separatedBy: "\n---\n")
        let index = [AppLanguage.kk: 0, .ru: 1, .en: 2][language]!
        guard sections.indices.contains(index) else { return [] }
        var paragraphs = sections[index].components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        // Заголовок языка («## Русский») и общий заголовок со ссылками на языки в приложении не нужны.
        paragraphs.removeAll { $0.isEmpty || $0.hasPrefix("## ") || $0.hasPrefix("# ") || $0.hasPrefix("[Қазақша]") }
        return paragraphs
    }
}

private struct LicensesView: View {
    private let files = (Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: "Licenses") ?? [])
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

    var body: some View {
        List(files, id: \.self) { file in
            NavigationLink(name(file)) { LicenseView(file: file).navigationTitle(name(file)) }
        }
        .navigationTitle(tr("Тексты лицензий"))
    }

    private func name(_ file: URL) -> String { file.deletingPathExtension().lastPathComponent }
}

private struct LicenseView: View {
    let file: URL
    @State private var paragraphs: [String] = []

    var body: some View {
        ScrollView {
            // Самый длинный текст — сотни страниц, поэтому рисуется по абзацам.
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { Text($1).font(.footnote).textSelection(.enabled) }
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { paragraphs = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: "\n\n") }
    }
}
