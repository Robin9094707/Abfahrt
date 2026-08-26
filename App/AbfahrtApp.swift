import SwiftUI

@main
struct AbfahrtApp: App {
    @State private var model = AbfahrtModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.handleDeepLink($0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { model.scheduleBackgroundRefresh() }
                    if phase == .active { model.liveActivityService.refreshState() }
                }
        }
        .backgroundTask(.appRefresh("eu.rjuhas.abfahrt.refresh")) {
            await model.performBackgroundRefresh()
        }
    }
}
