import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        TabView(selection: $model.selectedTab) {
            Tab("Hier", systemImage: "location.fill", value: AppTab.here) {
                HereView()
            }
            Tab("Route", systemImage: "arrow.triangle.turn.up.right.diamond.fill", value: AppTab.route) {
                PlanView()
            }
            .badge(model.navigation == nil ? 0 : 1)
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
        .preferredColorScheme(.dark)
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
        .fullScreenCover(isPresented: $model.showNavigation) {
            LiveNavigationView()
                .environment(model)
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
            .alarmEditorHost()
            .environment(model)
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $model.showCheckInPicker) {
            if let stop = model.hereStop {
                CheckInPicker(stop: stop)
                    .environment(model)
                    .presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $model.showAlarmPlanner) {
            AlarmPlannerView()
                .environment(model)
        }
        .sheet(isPresented: $model.showMessages) {
            MessagesView()
                .environment(model)
        }
        .alarmEditorHost(isRoot: true)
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
