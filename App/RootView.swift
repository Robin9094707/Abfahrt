import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        TabView(selection: $model.selectedTab) {
            Tab("Hier", systemImage: "location.fill", value: AppTab.here) {
                HereView()
            }
            Tab("Karte", systemImage: "map.fill", value: AppTab.map) {
                MapExplorerView()
            }
            Tab("Meine", systemImage: "pin.fill", value: AppTab.mine) {
                MineView()
            }
            .badge(model.checkIn == nil ? 0 : 1)
            Tab(value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        .tint(Palette.accent)
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay(alignment: .top) {
            if let toast = model.toast {
                ToastView(toast: toast)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.9)))
                    .onTapGesture { model.toast = nil }
            }
        }
        .sheet(isPresented: $model.showTrip) {
            TripView()
                .environment(model)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsView()
                .environment(model)
        }
        .sheet(item: $model.presentedStop) { stop in
            NavigationStack {
                StopView(stop: stop)
                    .appDestinations()
            }
            .environment(model)
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: Binding(
            get: { !model.settings.hasOnboarded },
            set: { _ in }
        )) {
            OnboardingView {
                model.finishOnboarding()
            }
            .environment(model)
        }
    }
}
