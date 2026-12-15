import MapKit
import SwiftUI

/// Details einer Verbindung mit Karte, Zeitstrahl und Start der Navigation.
struct JourneyDetailView: View {
    @Environment(AppModel.self) private var model
    let journey: Journey
    @State private var camera: MapCameraPosition = .automatic
    @State private var starting = false

    /// Live-Version aus den regelmäßig aktualisierten Ergebnissen.
    private var current: Journey {
        model.planResults.first { $0.id == journey.id } ?? journey
    }

    var body: some View {
        ZStack {
            AmbientBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Map(position: $camera) {
                        JourneyMapContent(journey: current)
                        UserAnnotation()
                    }
                    .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Surface.stroke))

                    summary
                    startButton

                    JourneyTimeline(journey: current)
                        .padding(16)
                        .glassCard(cornerRadius: 24)

                    let hints = Array(Set(current.legs.flatMap(\.hints))).sorted()
                    if !hints.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionTitle(title: "Hinweise", symbol: "info.circle.fill")
                            ForEach(hints, id: \.self) { hint in
                                Text(hint).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(current.destinationName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { camera = .fitting(current.allPoints) }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let first = current.legs.first { LiveTime(point: first.origin, font: .title.weight(.bold)) }
                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                if let last = current.legs.last { LiveTime(point: last.destination, font: .title.weight(.bold)) }
                Spacer()
                if current.isRealtime { LiveBadge() }
            }
            HStack(spacing: 14) {
                Label(JourneyCard.durationText(current.duration), systemImage: "clock")
                Label(current.interchanges == 0 ? "Direkt" : "\(current.interchanges) Umstiege", systemImage: "arrow.triangle.swap")
                if current.walkingDistance > 0 {
                    Label(DistanceText.short(current.walkingDistance), systemImage: "figure.walk")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            LegBar(journey: current, height: 30)
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private var startButton: some View {
        Button {
            starting = true
            Task {
                await model.startNavigation(current)
                starting = false
            }
        } label: {
            HStack(spacing: 10) {
                if starting { ProgressView().tint(.white) } else { Image(systemName: "location.north.line.fill") }
                Text(model.navigation == nil ? "Navigation starten" : "Diese Route navigieren")
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Capsule().fill(Palette.accent.gradient))
        }
        .buttonStyle(.pressable)
        .disabled(starting)
        .sensoryFeedback(.success, trigger: starting)
    }
}
