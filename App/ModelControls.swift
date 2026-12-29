import SwiftUI

/// Ход загрузки модели и ошибка: на первом экране и в настройках одинаковые.
struct ModelControls: View {
    let store: ModelStore

    var body: some View {
        if let error = store.error { Text(error).foregroundStyle(.red) }
        if let kind = store.downloading {
            ProgressView(value: store.progress) {
                Text(store.isWaitingForWiFi ? "Жду Wi-Fi" : "Скачиваю модель \(kind.title)")
            } currentValueLabel: {
                Text("\(store.progress.formatted(.percent.precision(.fractionLength(0)))) из \(kind.sizeText)")
            }
            if store.isWaitingForWiFi {
                Button("Скачать по мобильной сети") { Task { await store.download(kind, allowsCellular: true) } }
            }
            Button("Остановить", role: .destructive) { Task { await store.stop() } }
        }
    }
}
