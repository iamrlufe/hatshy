import SwiftUI

struct RecordView: View {
    let model: AppModel
    @State var record: Record
    @State private var player: Player
    @State private var text = ""
    @State private var original: String?
    @State private var isLoaded = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var name = ""
    @State private var readAlong = ReadAlong()
    /// Вместо поля для правки показан текст, который идёт за звуком.
    @State private var isReading = false
    @State private var isCopied = false
    @State private var isRenaming = false
    @State private var error: String?
    @FocusState private var isEditing: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, record: Record) {
        self.model = model
        _record = State(initialValue: record)
        _player = State(initialValue: Player(model: model))
    }

    var body: some View {
        Group {
            if isReading {
                ReadAlongView(content: readAlong, player: player)
            } else {
                TextEditor(text: $text)
                    .focused($isEditing).font(.title3).lineSpacing(4)
                    .scrollContentBackground(.hidden).padding(.horizontal, 16)
                    .accessibilityLabel("Текст записи")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.ink.ignoresSafeArea() }
        .safeAreaInset(edge: .top) {
            if !isEditing, record.audio != nil {
                WavePlayer(player: player).padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
        .safeAreaInset(edge: .bottom) { if !isEditing { controls } }
        .navigationTitle(record.title(text: text))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !isLoaded else { return }
            original = record.text == nil ? nil : model.records.text(of: record)
            text = original ?? ""
            isLoaded = true
        }
        .onDisappear { saveDraft(); player.stop() }
        .onChange(of: scenePhase) { if scenePhase != .active { saveDraft() } }
        .onChange(of: isEditing) { if !isEditing { saveDraft() } }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.45))
            isCopied = false
        }
        .task(id: record.audio) { if let audio = record.audio { await player.load(audio) } }
        .onChange(of: player.isPlaying) {
            guard player.isPlaying, !isReading else { return }
            isEditing = false
            readAlong = ReadAlong(text: text, timing: model.records.timing(of: record))
            isReading = !readAlong.lines.isEmpty
        }
        .onChange(of: text) { isCopied = false }
        .task(id: text) {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            if !Task.isCancelled { saveDraft() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Действия", systemImage: "ellipsis") {
                    Button("Переименовать", systemImage: "pencil") {
                        guard saveDraft() else { return }
                        name = record.isAutoNamed ? "" : record.name
                        isRenaming = true
                    }
                    Button("Удалить", systemImage: "trash", role: .destructive) {
                        guard saveDraft() else { return }
                        perform {
                            player.stop()
                            try model.records.delete(record)
                            isLoaded = false
                            dismiss()
                        }
                    }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { isEditing = false }
            }
        }
        .alert("Название", isPresented: $isRenaming) {
            TextField("Название", text: $name)
            Button("Сохранить") { perform { record = try model.records.rename(record, to: name) } }
            Button("Отмена", role: .cancel) {}
        }
        .errorAlert($error)
        .errorAlert($player.error)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { UIPasteboard.general.string = text; isCopied = true } label: {
                ZStack {
                    if isCopied { Label { Text("Скопировано") } icon: { DrawnCheck() }.transition(Motion.rise) }
                    else { Label("Скопировать", systemImage: "doc.on.doc").transition(Motion.rise) }
                }
                .motion(0.275, value: isCopied).frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassButtonStyle(isProminent: true)).disabled(text.isEmpty)
            if isReading {
                Button("Править текст", systemImage: "pencil") {
                    player.stop()
                    isReading = false
                    isEditing = true
                }
                .labelStyle(.iconOnly)
            }
            Menu {
                if !text.isEmpty { ShareLink(item: text) { Label("Текст", systemImage: "text.alignleft") } }
                if let file = record.text { ShareLink(item: file) { Label("Текст файлом", systemImage: "doc.text") } }
                if let audio = record.audio { ShareLink(item: audio) { Label("Звук", systemImage: "waveform") } }
                if record.files.count > 1 { ShareLink(items: record.files) { Label("Звук и текст", systemImage: "square.and.arrow.up.on.square") } }
            } label: {
                Label("Отправить", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }
            .menuStyle(.button)
        }
        .buttonStyle(GlassButtonStyle())
        .glassControls()
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    /// После конфликта продолжаем редактировать отдельную копию, исходный файл не трогаем.
    @discardableResult
    private func saveDraft() -> Bool {
        guard isLoaded, text != (original ?? "") else { return true }
        do {
            let previous = record.name
            record = try model.records.setText(text, of: record, replacing: original)
            original = text
            if record.name != previous {
                player.stop()
                isReading = false
                model.error = tr("Файл изменили или удалили. Твои правки сохранены в отдельной копии.")
                return false
            }
            return true
        } catch {
            model.error = error.localizedDescription
            return false
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }
}

/// Подсветка идёт за звуком. Нажал на слово — запись играет с него.
private struct ReadAlongView: View {
    let content: ReadAlong
    let player: Player

    var body: some View {
        let current = content.index(at: player.time) ?? -1
        let line = content.lines.last { $0.id <= current }?.id
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(content.lines) { line in
                        LineView(line: line, current: min(max(current, line.id - 1), line.id + line.words.count)).equatable()
                    }
                }
                .padding(20)
            }
            .onChange(of: line) { withAnimation { proxy.scrollTo(line, anchor: .center) } }
        }
        .environment(\.openURL, OpenURLAction { url in
            if let index = Int(url.lastPathComponent), content.starts.indices.contains(index) {
                player.seek(content.starts[index])
                if !player.isPlaying { player.toggle() }
            }
            return .handled
        })
    }

    /// Перерисовывается только строка, где сменилось слово.
    private struct LineView: View, Equatable {
        let line: ReadAlong.Line
        let current: Int

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                if let first = line.words.first, first.start.isFinite, first.start >= 0 {
                    Text(Duration.seconds(first.start), format: .time(pattern: .minuteSecond))
                        .font(.footnote.weight(.medium).monospacedDigit()).foregroundStyle(Color.ocean)
                }
                Text(styled).font(.title3).lineSpacing(6)
                    .accessibilityRepresentation { Text(line.words.map(\.text).joined(separator: " ")) }
            }
        }

        private var styled: AttributedString {
            var result = AttributedString()
            for (i, word) in line.words.enumerated() {
                let index = line.id + i
                var part = AttributedString(word.text)
                part.link = URL(string: "word:/\(index)")
                part.foregroundColor = .primary
                if index == current {
                    part.foregroundColor = .onFlame
                    part.backgroundColor = .flame
                }
                result += part + AttributedString(" ")
            }
            return result
        }
    }
}
