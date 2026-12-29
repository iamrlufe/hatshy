import SwiftUI

@main
struct DiktovkaApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .onOpenURL { model.open($0) }
                #if DEBUG
                .task { await Bench.runIfRequested() }
                #endif
        }
    }
}
