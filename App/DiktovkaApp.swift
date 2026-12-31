import SwiftUI

@main
struct DiktovkaApp: App {
    @UIApplicationDelegateAdaptor(DownloadEvents.self) private var downloadEvents
    @State private var model = AppModel()
    @AppStorage(Theme.key) private var theme = Theme.auto
    private let interface = Interface.shared

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .environment(\.locale, interface.language.locale)
                .onChange(of: theme, initial: true) { theme.apply() }
                .onOpenURL { model.open($0) }
                #if DEBUG
                .task { await Bench.runIfRequested() }
                #endif
        }
    }
}

/// Возвращаем iOS управление после доставки событий фоновой загрузки, в том числе после перезапуска.
@MainActor
final class DownloadEvents: NSObject, UIApplicationDelegate {
    private static var completion: (() -> Void)?

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == ModelStore.sessionID else { completionHandler(); return }
        Self.completion = completionHandler
    }

    static func finish() {
        let callback = completion
        completion = nil
        callback?()
    }
}
