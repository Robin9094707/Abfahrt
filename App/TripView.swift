import MapKit
import SwiftUI

/// Eingecheckte Fahrt: Karte mit Fahrzeug, nächster Halt, Ausstiegs-Wecker.
struct TripView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmCheckout = false

    var body: some View {
        NavigationStack {
            if let checkIn = model.checkIn {
                content(checkIn)
                    .navigationTitle("\(checkIn.departure.line) → \(checkIn.departure.destination)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { dismiss() } label: { Image(systemName: "chevron.down") }
                                .accessibilityLabel("Schließen")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Auschecken", role: .destructive) { confirmCheckout = true }
                        }
                    }
                    .confirmationDialog("Fahrt beenden?", isPresented: $confirmCheckout, titleVisibility: .visible) {
                        Button("Auschecken", role: .destructive) {
                            Task { await model.checkOut() }
                        }
                    } message: {
                        Text("Live-Aktivität und Ausstiegs-Wecker werden beendet.")
                    }
            } else {
                StateCard(
                    symbol: "checkmark.circle.fill",
                    title: "Fahrt beendet",
                    message: "Gute Weiterreise!",
                    actionTitle: "Schließen",
                    action: { dismiss() }
                )
                .padding()
            }
        }
        .task {
            while !Task.isCancelled {
                await model.refreshCheckIn()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func content(_ checkIn: CheckIn) -> some View {
        ZStack(alignment: .top) {
            if checkIn.route.contains(where: { $0.coordinate != nil }) {
                RouteMap(
                    route: checkIn.route,
                    mode: checkIn.departure.mode,
                    boardingIndex: checkIn.boardingIndex,
                    targetIndex: checkIn.exitIndex,
                    platformCoordinate: checkIn.departure.time > .now ? checkIn.departure.platform?.coordinate : nil,
                    followVehicle: true
                )
                .ignoresSafeArea()
            } else {
                AmbientBackground(tint: checkIn.departure.mode.tint)
            }

            ScrollView {
                VStack(spacing: 14) {
                    Color.clear.frame(height: checkIn.route.isEmpty ? 0 : 300)
                    statusCard(checkIn)
                    stopsCard(checkIn)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Status

    private func statusCard(_ checkIn: CheckIn) -> some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let now = context.date
            let progress = TripProgress.compute(route: checkIn.route, at: now)
            let boarding = checkIn.boardingIndex
            let target = checkIn.targetIndex
            let waiting = checkIn.departure.time > now

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    LineBadge(line: checkIn.departure.line, mode: checkIn.departure.mode, size: .large)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(waiting ? "WARTEN AUF ABFAHRT" : "UNTERWEGS")
                            .font(.caption2.weight(.heavy))
                            .tracking(1)
                            .foregroundStyle(checkIn.departure.mode.tint)
                        Text(checkIn.departure.destination)
                            .font(.title3.weight(.bold))
                            .lineLimit(1)
                    }
                    Spacer()
                    LiveDot()
                }

                if waiting {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Abfahrt ab \(checkIn.departure.stop.name)")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Countdown(date: checkIn.departure.time, cancelled: checkIn.departure.isCancelled, font: .system(size: 40))
                        }
                        Spacer()
                        if let platform = checkIn.departure.platformText {
                            Text(platform)
                                .font(.headline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .glassEffect(.regular.tint(Palette.accent.opacity(0.3)), in: .capsule)
                        }
                    }
                } else if let next = progress.nextIndex, next <= target, checkIn.route.indices.contains(next) {
                    let stop = checkIn.route[next]
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(next == target ? "Dein Ausstieg" : "Nächster Halt")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(stop.name)
                                .font(.title2.weight(.bold))
                                .lineLimit(2)
                                .contentTransition(.opacity)
                        }
                        Spacer()
                        if let arrival = stop.arrival {
                            Countdown(date: arrival, font: .title)
                        }
                    }
                } else {
                    Text("Ziel erreicht – du kannst auschecken.")
                        .font(.headline)
                }

                if !checkIn.route.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress.overall(from: boarding, to: target))
                            .tint(checkIn.departure.mode.tint)
                            .animation(.smooth, value: progress.overall(from: boarding, to: target))
                        HStack {
                            Text(checkIn.route[boarding].name)
                            Spacer()
                            if let targetStop = checkIn.targetStop {
                                Text("\(targetStop.name)\(targetStop.arrival.map { " · " + Formatting.clock($0) } ?? "")")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }

                if checkIn.exitStopID == nil, !checkIn.route.isEmpty {
                    Label("Tippe bei einem Halt auf die Glocke – Abfahrt weckt dich \(model.settings.exitAlertMinutes) Min vorher.", systemImage: "bell.badge")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .glassCard(cornerRadius: 30, tint: checkIn.departure.mode.tint)
        }
    }

    // MARK: Halte

    private func stopsCard(_ checkIn: CheckIn) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Halte", symbol: "list.bullet", detail: checkIn.exitIndex.map { "Ausstieg: \(checkIn.route[$0].name)" })
            if checkIn.route.isEmpty {
                Text("Der VRR liefert für diese Fahrt keine Haltestellenfolge. Live-Aktivität und Abfahrtszeit funktionieren trotzdem.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                StopTimeline(
                    route: checkIn.route,
                    mode: checkIn.departure.mode,
                    boardingIndex: checkIn.boardingIndex,
                    targetIndex: checkIn.exitIndex,
                    exitSelectable: true
                ) { stop in
                    Task {
                        await model.setExit(checkIn.exitStopID == stop.id ? nil : stop)
                    }
                }
            }
        }
        .cardPadding()
        .glassCard()
    }
}
