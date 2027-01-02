import SwiftUI

/// Ход загрузки модели и ошибка: на первом экране и в настройках одинаковые.
struct ModelControls: View {
    let store: ModelStore
    @State private var isDone = false

    var body: some View {
        Group { content }
            .onChange(of: store.downloading) { old, new in
                guard let old, new == nil, store.error == nil, store.installed.contains(old) else { return }
                isDone = true
            }
            .task(id: isDone) {
                guard isDone else { return }
                try? await Task.sleep(for: .seconds(2.5))
                isDone = false
            }
    }

    @ViewBuilder private var content: some View {
        if isDone { Label { Text("Модель готова") } icon: { DrawnCheck() }.foregroundStyle(Color.voice).transition(Motion.rise) }
        if let error = store.error { Text(error).foregroundStyle(.red).shake(on: error) }
        if let kind = store.downloading {
            ProgressView(value: store.progress) {
                Text(store.isWaitingForWiFi ? "Жду Wi-Fi" : "Скачиваю модель \(kind.title)")
            } currentValueLabel: {
                Text("\(store.progress.formatted(.percent.precision(.fractionLength(0)).locale(Interface.shared.language.locale))) · \(Int64(store.progress * Double(kind.totalSize)).fileSize) из \(kind.sizeText)")
                    .monospacedDigit()
            }
            .motion(0.42, value: store.progress)
            if store.isWaitingForWiFi {
                Button("Скачать по мобильной сети") { Task { await store.download(kind, allowsCellular: true) } }
            }
            Button("Остановить", role: .destructive) { Task { await store.stop() } }
        }
    }
}
