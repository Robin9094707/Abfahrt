import CoreLocation
import SwiftUI

struct OnboardingView: View {
    @Environment(AbfahrtModel.self) private var model
    let completion: () -> Void
    @State private var page = 0

    var body: some View {
        ZStack {
            AbfahrtBackground()
            VStack(spacing: 22) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(Color.cyan.opacity(0.17))
                        .frame(width: 148, height: 148)
                        .glassEffect(.regular, in: .circle)
                    Image(systemName: page == 0 ? "tram.fill" : page == 1 ? "location.fill.viewfinder" : "bell.and.waves.left.and.right.fill")
                        .font(.system(size: 62, weight: .semibold))
                        .foregroundStyle(.cyan.gradient)
                        .contentTransition(.symbolEffect(.replace))
                }

                VStack(spacing: 10) {
                    Text(title).font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text(message)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                HStack(spacing: 7) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule()
                            .fill(index == page ? Color.cyan : Color.secondary.opacity(0.25))
                            .frame(width: index == page ? 26 : 8, height: 8)
                    }
                }

                Spacer()

                VStack(spacing: 12) {
                    Button(page == 2 ? "Abfahrt starten" : "Weiter") {
                        if page < 2 {
                            withAnimation(.snappy) { page += 1 }
                            if page == 1 { model.locationService.requestPermission() }
                        } else {
                            completion()
                            Task { await model.refreshNearby() }
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)

                    if page < 2 {
                        Button("Überspringen", action: completion)
                            .buttonStyle(.glass)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
            }
        }
    }

    private var title: String {
        switch page {
        case 0: "Willkommen bei\nAbfahrt"
        case 1: "Alles in deiner Nähe"
        default: "Keinen Bus mehr verpassen"
        }
    }

    private var message: String {
        switch page {
        case 0: "Dein hochwertiger Live-Abfahrtsmonitor für VRR, Bus und Bahn."
        case 1: "Finde automatisch Haltestellen im einstellbaren Radius – auf der Karte und als Live-Liste."
        default: "Favoriten, Widgets, Dynamic Island, Live Activities und echte Systemalarme mit AlarmKit."
        }
    }
}

