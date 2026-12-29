import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var isImporting = false
    @State private var isCopied = false
    @State private var isSettingsShown = false
    @State private var path: [Screen] = []
    @FocusState private var isEditing: Bool

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.store.isReady { main } else { download }
            }
            .navigationTitle("Хатшы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Screen.records) { Label("Записи", systemImage: "list.bullet") }
                        .disabled(model.state != .idle)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Настройки", systemImage: "gearshape") { isSettingsShown = true }
                }
            }
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .records: RecordsView(model: model)
                case .record(let record): RecordView(model: model, record: record)
                }
            }
            .sheet(isPresented: $isSettingsShown) { SettingsView(model: model) }
        }
        .errorAlert($model.error)
        .onChange(of: model.state) { old, _ in
            // Диктовка с клавиатуры или присланный файл: ход работы виден только на главном экране.
            guard old == .idle else { return }
            path = []
            isSettingsShown = false
        }
    }

    private var download: some View {
        ContentUnavailableView {
            Label("Нужна модель", systemImage: "arrow.down.circle")
        } description: {
            Text(ModelKind.isWeakPhone
                 ? "Она распознаёт речь прямо на iPhone и скачивается один раз. Этому iPhone советуем «Лёгкую»: она быстрее и занимает меньше памяти, но ошибается чаще. Поменять можно в настройках."
                 : "Она распознаёт речь прямо на iPhone и скачивается один раз (\(ModelKind.four.sizeText)). Дальше приложение работает без интернета.")
        } actions: {
            Group {
                ModelControls(store: model.store)
                if model.store.isDownloading {
                } else if ModelKind.isWeakPhone {
                    Button("Скачать «Лёгкую», \(ModelKind.light.sizeText)") { Task { await model.store.download(.light) } }
                        .buttonStyle(.borderedProminent)
                    Button("Скачать 4 бита, \(ModelKind.four.sizeText)") { Task { await model.store.download(.four) } }
                } else {
                    Button("Скачать модель") { Task { await model.store.download(.four) } }
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private var main: some View {
        VStack(spacing: 16) {
            TextEditor(text: $model.text)
                .focused($isEditing)
                .disabled(model.state != .idle)
                .accessibilityLabel("Текст")
                .overlay(alignment: .topLeading) {
                    if model.text.isEmpty {
                        Text("Нажми на микрофон и говори: на казахском, русском или английском.")
                            .foregroundStyle(.secondary).padding(8).allowsHitTesting(false)
                    }
                }
            if let stats = model.stats {
                Text(stats).font(.caption).foregroundStyle(.secondary)
            }
            if model.hasSavedRecording, model.state == .idle {
                Button("Расшифровать сохранённую запись") { Task { await model.transcribeSaved() } }
            }
            HStack {
                Button(isCopied ? "Скопировано" : "Скопировать", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = model.text
                    isCopied = true
                }
                ShareLink("Поделиться", item: model.text)
            }
            .buttonStyle(.bordered)
            .disabled(model.text.isEmpty || model.state != .idle)
            status
            recordButton
        }
        .padding()
        .onChange(of: model.text) { isCopied = false }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Очистить", role: .destructive) { model.text = "" }
                    .disabled(model.text.isEmpty || model.state != .idle)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Открыть файл", systemImage: "folder") { isImporting = true }
                    .disabled(model.state != .idle)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { isEditing = false }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): model.open(url)
            case .failure(let error): model.error = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .idle:
            if let until = model.standbyUntil {
                VStack(spacing: 4) {
                    Text("Микрофон наготове для клавиатуры до \(until, format: .dateTime.hour().minute()). Пока не нажмёшь «Диктовать», звук не записывается.")
                        .font(.footnote).multilineTextAlignment(.center)
                    Button("Выключить микрофон") { model.turnOffMicrophone() }
                }
            }
        case .recording(let since):
            if model.handoff != nil {
                Text("Вернись в свой чат кнопкой ◀ слева вверху и говори. Когда закончишь, нажми «Готово» на клавиатуре.")
                    .multilineTextAlignment(.center)
            }
            Text(since, style: .timer).monospacedDigit().foregroundStyle(.red)
        case .transcribing(let progress): ProgressView("Расшифровываю…", value: progress)
        }
    }

    private var recordButton: some View {
        let isRecording = if case .recording = model.state { true } else { false }
        let isBusy = if case .transcribing = model.state { true } else { false }
        return Button {
            isEditing = false
            Task { await model.toggleRecording() }
        } label: {
            Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                .font(.title).foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(isBusy ? .gray : .red, in: .circle)
        }
        .disabled(isBusy)
        .accessibilityLabel(isRecording ? "Остановить запись" : "Начать запись")
    }
}
