import AVFoundation
import SwiftUI

enum Screen: Hashable { case records, record(Record) }

struct RecordsView: View {
    let model: AppModel
    @State private var error: String?

    var body: some View {
        List(model.records.items) { record in
            NavigationLink(value: Screen.record(record)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(record.name).font(.headline).lineLimit(1)
                        Spacer()
                        if record.audio != nil { Image(systemName: "waveform").accessibilityLabel("Есть звук") }
                        if record.text != nil { Image(systemName: "text.alignleft").accessibilityLabel("Есть текст") }
                    }
                    let text = model.records.text(of: record)
                    Text(text.isEmpty ? "Без текста" : String(text.prefix(200)))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .swipeActions(allowsFullSwipe: false) {
                Button("Удалить", role: .destructive) {
                    do { try model.records.delete(record) } catch { self.error = error.localizedDescription }
                }
            }
        }
        .overlay {
            if model.records.items.isEmpty {
                ContentUnavailableView("Записей пока нет", systemImage: "waveform",
                                       description: Text("Надиктуй что-нибудь в приложении: сохранятся и звук, и текст. Расшифровка открытого файла сохранится текстом."))
            }
        }
        .navigationTitle("Записи")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.records.reload() }
        .errorAlert($error)
    }
}

struct RecordView: View {
    let model: AppModel
    @State var record: Record
    @State private var text = ""
    @State private var name = ""
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var error: String?
    @FocusState private var isEditing: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            if let audio = record.audio { PlayerView(model: model, url: audio) }
            TextEditor(text: $text)
                .focused($isEditing)
                .accessibilityLabel("Текст записи")
            HStack {
                if let audio = record.audio { ShareLink(item: audio) { Label("Звук", systemImage: "waveform") } }
                if let file = record.text { ShareLink(item: file) { Label("Текст", systemImage: "doc.text") } }
                if record.files.count > 1 { ShareLink(items: record.files) { Label("Всё", systemImage: "square.and.arrow.up") } }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .navigationTitle(record.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { text = model.records.text(of: record) }
        .onChange(of: text) { old, new in
            guard new != model.records.text(of: record) else { return }
            perform {
                try model.records.setText(new, of: record)
                record = model.records.items.first { $0.name == record.name } ?? record
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Действия", systemImage: "ellipsis") {
                    Button("Скопировать текст", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                        .disabled(text.isEmpty)
                    Button("Переименовать", systemImage: "pencil") {
                        name = record.name
                        isRenaming = true
                    }
                    Button("Удалить", systemImage: "trash", role: .destructive) { isDeleting = true }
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
        .alert("Удалить запись?", isPresented: $isDeleting) {
            Button("Удалить", role: .destructive) {
                perform {
                    try model.records.delete(record)
                    dismiss()
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Звук и текст удалятся насовсем.")
        }
        .errorAlert($error)
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }
}

private struct PlayerView: View {
    let model: AppModel
    let url: URL
    @State private var player: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var time = 0.0
    @State private var error: String?

    var body: some View {
        HStack(spacing: 12) {
            Button(isPlaying ? "Пауза" : "Слушать", systemImage: isPlaying ? "pause.fill" : "play.fill") { toggle() }
                .labelStyle(.iconOnly).font(.title2).frame(width: 44, height: 44)
                .disabled(player == nil || model.state != .idle)
            Slider(value: .init(get: { time }, set: { time = $0; player?.currentTime = $0 }), in: 0...max(player?.duration ?? 0, 0.1))
                .accessibilityLabel("Место в записи")
            Text(Duration.seconds(isPlaying || time > 0 ? time : player?.duration ?? 0), format: .time(pattern: .minuteSecond))
                .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
        }
        // При переименовании файл тот же, меняется только путь.
        .task(id: url) {
            stop()
            do { player = try AVAudioPlayer(contentsOf: url) } catch { self.error = error.localizedDescription }
        }
        .task(id: isPlaying) {
            while isPlaying, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let player else { return }
                time = player.isPlaying ? player.currentTime : 0
                if !player.isPlaying { stop() }
            }
        }
        .onDisappear { stop() }
        .errorAlert($error)
    }

    private func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        // Пока микрофон наготове, звук играть нельзя.
        model.turnOffMicrophone()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            isPlaying = player.play()
        } catch { self.error = error.localizedDescription }
    }

    private func stop() {
        guard isPlaying else { return }
        isPlaying = false
        player?.stop()
        // Если уже началась новая диктовка, сессия занята ею.
        if model.state == .idle, model.standbyUntil == nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

extension View {
    func errorAlert(_ error: Binding<String?>) -> some View {
        alert("Ошибка", isPresented: .init(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}
