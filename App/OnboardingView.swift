import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var appeared = false
    let finish: () -> Void

    var body: some View {
        ZStack {
            AmbientBackground()
            VStack(spacing: 28) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(Palette.accent.gradient)
                        .frame(width: 120, height: 120)
                        .shadow(color: Palette.accent.opacity(0.5), radius: 30)
                    Image(systemName: "bus.fill")
                        .font(.system(size: 52, weight: .bold))
                        .foregroundStyle(.white)
                        .symbolEffect(.bounce, value: appeared)
                }
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

                VStack(spacing: 10) {
                    Text("Abfahrt")
                        .font(.system(size: 44, weight: .heavy, design: .rounded))
                    Text("App öffnen – sehen, was hier gleich fährt.")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 16)

                VStack(alignment: .leading, spacing: 16) {
                    feature("location.fill.viewfinder", "Haltestelle & Steig automatisch", "Erkennt, wo du stehst, und zeigt deine Abfahrten zuerst.")
                    feature("pin.fill", "Linien je Richtung anpinnen", "Deine Busse auf einen Blick – an jeder Haltestelle.")
                    feature("figure.walk.arrival", "Einchecken & Ausstieg-Wecker", "Live-Karte, nächster Halt und Dynamic Island.")
                }
                .padding(20)
                .glassCard(cornerRadius: 28)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 30)

                Spacer()

                VStack(spacing: 10) {
                    Button {
                        model.location.requestPermission()
                        finish()
                    } label: {
                        Label("Standort freigeben & los", systemImage: "location.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.accent)

                    Button("Später – erst suchen") {
                        finish()
                        model.selectedTab = .search
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                    Text("Kein Konto, kein Server, kein Tracking. Daten direkt vom VRR.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .opacity(appeared ? 1 : 0)
            }
            .padding(24)
        }
        .onAppear {
            withAnimation(.spring(duration: 0.9, bounce: 0.35)) { appeared = true }
        }
    }

    private func feature(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
