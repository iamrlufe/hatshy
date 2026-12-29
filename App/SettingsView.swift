import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @AppStorage(KeyboardSettings.sound, store: KeyboardSettings.store) private var hasSound = true
    @AppStorage(KeyboardSettings.haptic, store: KeyboardSettings.store) private var hasHaptic = true
    @AppStorage(KeyboardSettings.autocorrection, store: KeyboardSettings.store) private var hasAutocorrection = true
    @State private var language = SpeechLanguage.selected
    @State private var isForgetShown = false
    @State private var deleting: ModelKind?
    @State private var isForgotten = false
    @State private var error: String?
    @State private var haptic = UIImpactFeedbackGenerator(style: .light)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Автокоррекция", isOn: $hasAutocorrection)
                } header: {
                    Text("Набор")
                } footer: {
                    Text("Исправляет слово, когда нажимаешь пробел или знак: «калай» → «қалай». Чтобы вернуть своё, сразу нажми «удалить». Если выключить, останутся только подсказки.")
                }

                Section {
                    Toggle("Звук", isOn: $hasSound)
                    Toggle("Виброотклик", isOn: $hasHaptic)
                } header: {
                    Text("Отклик клавиатуры")
                } footer: {
                    Text("Нужен «Полный доступ». В беззвучном режиме iPhone щелчков не слышно.")
                }
                .onChange(of: hasSound) { if hasSound { Feedback.click() } }
                .onChange(of: hasHaptic) { if hasHaptic { haptic.impactOccurred() } }

                Section {
                    Picker("Микрофон наготове", selection: $model.standbyMinutes) {
                        Text("5 минут").tag(5)
                        Text("15 минут").tag(15)
                        Text("1 час").tag(60)
                        Text("Не держать").tag(0)
                    }
                } header: {
                    Text("Диктовка с клавиатуры")
                } footer: {
                    Text("Пока микрофон наготове, диктовать можно прямо в чате, без перехода в приложение. Батарея садится быстрее.")
                }

                Section {
                    ForEach(ModelKind.allCases) { kind in modelRow(kind) }
                    ModelControls(store: model.store)
                    ForEach(ModelKind.allCases.filter(model.store.installed.contains)) { kind in
                        Button("Удалить модель \(kind.title)", role: .destructive) { deleting = kind }
                            .disabled(model.state != .idle)
                    }
                } header: {
                    Text("Модель распознавания")
                } footer: {
                    Text("\(ModelKind.isWeakPhone ? "Этому iPhone советуем «Лёгкую»: на 4 бита может не хватить памяти. Но" : "Советуем 4 бита. «Лёгкая» нужна для слабых iPhone и когда мало места:") она ошибается вдвое чаще, а казахские суммы пишет неверно (4000 вместо 400 000), проверяй их. У 8 бит точность почти как у 4, но iOS может закрыть приложение в фоне из-за нехватки памяти.\(ModelKind.eight.isSupported ? "" : " На этом iPhone памяти для 8 бит не хватит.") Все понимают казахский, русский и английский без интернета и скачиваются только по Wi-Fi.")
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

                Section {
                    Button("Забыть мои слова", role: .destructive) { isForgetShown = true }
                        .disabled(isForgotten)
                } header: {
                    Text("Подсказки")
                } footer: {
                    Text(isForgotten ? "Слова сотрутся, когда ты в следующий раз откроешь клавиатуру."
                                     : "Клавиатура запоминает слова, которые ты печатаешь. Они хранятся только на этом iPhone.")
                }

                Section {
                    Button("Открыть настройки iOS") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                } header: {
                    Text("Как включить клавиатуру")
                } footer: {
                    Text("В настройках «Хатшы» открой «Клавиатуры», включи «Хатшы» и «Полный доступ». В чате выбери её, удерживая глобус.")
                }

                Section {
                    Link("HeliBoard", destination: URL(string: "https://codeberg.org/Helium314/aosp-dictionaries")!)
                    Link("FrequencyWords", destination: URL(string: "https://github.com/hermitdave/FrequencyWords")!)
                } header: {
                    Text("Словари и лицензии")
                } footer: {
                    Text("Подсказки собраны из списков HeliBoard (Leipzig Corpora Collection, CC BY 4.0) и FrequencyWords (Hermit Dave, OpenSubtitles, CC BY-SA 4.0). Списки объединены и дополнены; итоговый словарь — CC BY-SA 4.0.")
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
            .confirmationDialog("Клавиатура забудет слова, которые запомнила, пока ты печатал. Вернуть их нельзя.",
                                isPresented: $isForgetShown, titleVisibility: .visible) {
                Button("Забыть мои слова", role: .destructive) {
                    do {
                        try Handoff.shared?.forgetWords()
                        isForgotten = true
                    } catch { self.error = error.localizedDescription }
                }
            }
            .confirmationDialog(model.store.installed.count > 1
                                    ? "Останется другая модель, диктовка продолжит работать."
                                    : "Диктовка перестанет работать, пока не скачаешь модель снова. Набор и подсказки останутся.",
                                isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
                                titleVisibility: .visible, presenting: deleting) { kind in
                Button("Удалить модель \(kind.title)", role: .destructive) {
                    Task { do { try await model.deleteModel(kind) } catch { self.error = error.localizedDescription } }
                }
            }
            .errorAlert($error)
        }
    }

    private func modelRow(_ kind: ModelKind) -> some View {
        let store = model.store
        let isInstalled = store.installed.contains(kind)
        return Button {
            Task { if isInstalled { await model.selectModel(kind) } else { await store.download(kind) } }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(kind.title).foregroundStyle(Color.primary)
                    Text(kind.sizeText).font(.footnote).foregroundStyle(Color.secondary)
                }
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
