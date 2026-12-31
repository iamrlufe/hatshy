import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Главный экран: лента записей по дням, снизу микрофон.
struct FeedView: View {
    let model: AppModel
    @Binding var isSettingsShown: Bool
    @AppStorage("isKeyboardHintHidden") private var isKeyboardHintHidden = false
    @State private var isKeyboardAdded = KeyboardStatus.isAdded
    @State private var isImporting = false
    @State private var query = ""
    @State private var days: Records.Days = []
    private struct Search: Equatable {
        let query: String
        let revision: Int
    }
    @State private var error: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let search = Search(query: query, revision: model.records.revision)
        List {
            if query.isEmpty { hints.listRowBackground(Color.surface) }
            ForEach(days, id: \.day) { day, records in
                Section(Self.title(day)) {
                    ForEach(records) { record in
                        NavigationLink(value: record) { RecordRow(record: record, records: model.records, query: query) }
                            .swipeActions(allowsFullSwipe: false) {
                                Button("Удалить", role: .destructive) {
                                    do { try model.records.delete(record) } catch { self.error = error.localizedDescription }
                                }
                            }
                    }
                }
                .listRowBackground(Color.surface)
            }
        }
        .scrollContentBackground(.hidden).background { Color.ink.ignoresSafeArea() }
        .animation(.default, value: model.records.items)
        .overlay {
            if days.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("Записей пока нет", systemImage: "waveform",
                                           description: Text("Нажми на микрофон и говори. Здесь сохранятся звук и текст."))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .navigationTitle(tr("Записи"))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Поиск по тексту")
        .toolbar { Button("Настройки", systemImage: "gearshape") { isSettingsShown = true } }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .refreshable { await model.records.refresh() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            isKeyboardAdded = KeyboardStatus.isAdded
            await model.records.refresh()
        }
        .task(id: search) {
            if !search.query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            let result = await model.records.days(matching: search.query)
            guard !Task.isCancelled, search.revision == model.records.revision else { return }
            days = result
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): model.open(url, source: .picker)
            case .failure(let error): self.error = error.localizedDescription
            }
        }
        .errorAlert($error)
    }

    @ViewBuilder private var hints: some View {
        if !model.store.isReady {
            Section {
                Label("Для диктовки нужна модель", systemImage: "arrow.down.circle").font(.headline)
                ModelControls(store: model.store)
                if !model.store.isDownloading {
                    Button("Скачать, \(ModelKind.recommended.sizeText)") { Task { await model.store.download(.recommended) } }
                }
            }
        }
        if !model.savedRecordings.isEmpty, model.store.isReady {
            Section("Расшифровать сохранённую запись") {
                ForEach(model.savedRecordings, id: \.self) { url in
                    HStack {
                        Button { Task { await model.transcribeSaved(url) } } label: {
                            Label(AppModel.date(of: url).formatted(date: .abbreviated, time: .standard),
                                  systemImage: "waveform.badge.exclamationmark")
                        }
                        Spacer()
                        ShareLink(item: url) { Label("Отправить", systemImage: "square.and.arrow.up").labelStyle(.iconOnly) }
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        if !isKeyboardAdded, !isKeyboardHintHidden {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Диктуй прямо в WhatsApp", systemImage: "keyboard").font(.headline)
                        Spacer()
                        Button("Скрыть подсказку", systemImage: "xmark") { isKeyboardHintHidden = true }
                            .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44)
                    }
                    Text("Включи казахскую клавиатуру: в настройках открой «Клавиатуры», включи «Хатшы» и «Полный доступ».")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Включить клавиатуру") { KeyboardStatus.openSettings() }
                        .buttonStyle(GlassButtonStyle(isProminent: true)).padding(.top, 4)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            if let record = model.records.deleted {
                UndoPill(duration: model.records.undoTime) { do { try model.records.undoDelete() } catch { self.error = error.localizedDescription } }
                    .id(record.id).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let until = model.standbyUntil {
                HStack {
                    Label("Микрофон наготове до \(until, format: .dateTime.hour().minute())", systemImage: "mic")
                    Spacer()
                    Button("Выключить") { model.turnOffMicrophone() }
                }
                .font(.footnote).padding(.horizontal, 16).frame(minHeight: 44).glass()
            } else if model.state == .idle, model.store.isReady {
                HStack {
                    Label("Для диктовки с клавиатуры", systemImage: "keyboard")
                    Spacer()
                    Button("Включить микрофон") { Task { await model.enableStandby() } }
                }
                .font(.footnote).padding(.horizontal, 16).frame(minHeight: 44).glass()
            }
            RoundButton(title: "Начать запись", icon: "mic.fill", color: .flame) { Task { await model.toggleRecording() } }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    Button { isImporting = true } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "waveform.badge.plus").font(.title2)
                            Text("Файл").font(.caption)
                        }
                        .frame(width: 64, height: 64).contentShape(.circle).glass(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Расшифровать аудиофайл")
                }
                .disabled(!model.store.isReady)
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
        .animation(.snappy, value: model.records.deleted)
        // Строки ленты растворяются под кнопками.
        .background { LinearGradient(colors: [.ink.opacity(0), .ink.opacity(0.95)], startPoint: .top, endPoint: .center).ignoresSafeArea().allowsHitTesting(false) }
    }

    /// «Сегодня», «Вчера» и дата на языке интерфейса. Форматтер не хранится: язык может смениться.
    private static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Interface.shared.language.locale
        formatter.dateStyle = .long
        formatter.doesRelativeDateFormatting = true
        return formatter
    }

    private static func title(_ day: Date) -> String { dayFormatter().string(from: day) }
}

private struct RecordRow: View {
    let record: Record
    let records: Records
    let query: String
    @State private var duration: Duration?
    @State private var isCopied = false

    var body: some View {
        let text = records.text(of: record)
        let preview = records.preview(of: record, matching: query)
        VStack(alignment: .leading, spacing: 4) {
            Text(records.title(of: record).highlighted(query)).font(.headline).lineLimit(1)
            if !preview.isEmpty { Text(preview.highlighted(query)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            HStack(spacing: 8) {
                Text(record.date, format: .dateTime.hour().minute())
                if let duration {
                    Image(systemName: "waveform").accessibilityLabel("Звук")
                    Text(duration, format: .time(pattern: .minuteSecond))
                }
                Spacer()
                if !text.isEmpty {
                    Button {
                        UIPasteboard.general.string = text
                        isCopied = true
                    } label: {
                        ZStack {
                            if isCopied { DrawnCheck(size: 22) } else { Image(systemName: "doc.on.doc").transition(Motion.grow) }
                        }
                            .motion(0.29, value: isCopied)
                    }
                    .accessibilityLabel(isCopied ? tr("Скопировано") : tr("Скопировать"))
                    .buttonStyle(PressStyle()).font(.body)
                    .frame(minWidth: 44, minHeight: 36, alignment: .trailing).contentShape(.rect)
                }
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .task(id: record.audio) {
            guard let audio = record.audio else { duration = nil; return }
            duration = (try? await AVURLAsset(url: audio).load(.duration)).map { .seconds($0.seconds) }
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.45))
            isCopied = false
        }
    }
}

/// Запись уже исчезла из ленты, но её ещё можно вернуть. Кольцо показывает, сколько осталось.
private struct UndoPill: View {
    let duration: Double
    let undo: () -> Void
    @State private var left = 1.0

    var body: some View {
        Button(action: undo) {
            HStack(spacing: 10) {
                Circle().trim(from: 0, to: left).stroke(Color.voice, style: .init(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 20, height: 20)
                Text("Запись удалена").foregroundStyle(.secondary)
                Text("Вернуть").fontWeight(.semibold).foregroundStyle(Color.voice)
            }
            .padding(.horizontal, 18).frame(minHeight: 48).contentShape(.capsule).glass()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Запись удалена. Вернуть")
        .onAppear {
            withAnimation(.linear(duration: duration)) { left = 0 }
            AccessibilityNotification.Announcement(tr("Запись удалена, её можно вернуть")).post()
        }
    }
}
