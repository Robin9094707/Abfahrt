import SwiftUI

struct RootView: View {
    @Environment(AbfahrtModel.self) private var model
    @State private var showOnboarding = false

    var body: some View {
        @Bindable var model = model

        TabView(selection: $model.selectedTab) {
            NearbyView()
                .tabItem { Label("Nähe", systemImage: "location.fill") }
                .tag(AppTab.nearby)

            SearchView()
                .tabItem { Label("Suchen", systemImage: "magnifyingglass") }
                .tag(AppTab.search)

            FavoritesView()
                .tabItem { Label("Favoriten", systemImage: "star.fill") }
                .badge(model.reminders.filter { $0.fireDate > .now }.count)
                .tag(AppTab.favorites)

            SettingsView()
                .tabItem { Label("Mehr", systemImage: "slider.horizontal.3") }
                .tag(AppTab.settings)
        }
        .tint(.cyan)
        .onAppear { showOnboarding = !model.settings.hasCompletedOnboarding }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                model.completeOnboarding()
                showOnboarding = false
            }
            .environment(model)
        }
        .sheet(item: $model.deepLinkedStop) { stop in
            NavigationStack { StopDetailView(stop: stop) }
                .environment(model)
        }
    }
}

