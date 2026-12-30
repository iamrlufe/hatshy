import SwiftUI

@main
struct DiktovkaApp: App {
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
