import SwiftUI

@main
struct AbfahrtApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.handle($0) }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active: model.becameActive()
                    case .background: model.movedToBackground()
                    default: break
                    }
                }
        }
        .backgroundTask(.appRefresh("eu.rjuhas.abfahrt.refresh")) {
            await model.performBackgroundRefresh()
        }
    }
}
