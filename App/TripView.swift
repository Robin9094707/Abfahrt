import MapKit
import SwiftUI

/// Eingecheckte Fahrt: Straßenkarte mit Fahrzeug, GPS-Status, nächster Halt, Ausstiegs-Wecker.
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
                        Text("Live-Aktivität, GPS-Verfolgung und Ausstiegs-Wecker werden beendet.")
                    }
            } else {
                ZStack {
                    Color.black.ignoresSafeArea()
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
        }
        .alarmEditorHost()
        .task {
            while !Task.isCancelled {
                await model.refreshCheckIn()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func content(_ checkIn: CheckIn) -> some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if checkIn.route.contains(where: { $0.coordinate != nil }) {
                RouteMap(
                    route: checkIn.route,
                    mode: checkIn.departure.mode,
                    boardingIndex: checkIn.boardingIndex,
                    targetIndex: checkIn.exitIndex,
                    platformCoordinate: checkIn.boardedAt == nil ? checkIn.departure.platform?.coordinate : nil,
                    followVehicle: model.tripLive?.phase == .riding,
                    street: model.tripStreet,
                    livePosition: model.tripLive?.phase == .riding ? model.tripLive?.position : nil
                )
                .frame(height: 420)
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
                .ignoresSafeArea(edges: .top)
            }

            ScrollView {
                VStack(spacing: 14) {
                    Color.clear.frame(height: checkIn.route.isEmpty ? 0 : 280)
                        .allowsHitTesting(false)
                    if model.tripLive?.phase == .missed { missedCard(checkIn) }
                    statusCard(checkIn)
                    VehicleScanCard().id(checkIn.departure.id)
                    stopsCard(checkIn)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Verpasst

    private func missedCard(_ checkIn: CheckIn) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Bus verpasst?", systemImage: "exclamationmark.bubble.fill")
                .font(.headline)
                .foregroundStyle(Palette.delay)
            Text("\(checkIn.departure.line) ist um \(Formatting.clock(checkIn.departure.time)) abgefahren, du bist aber noch an der Haltestelle.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let next = model.missedAlternative {
                Button {
                    Task { await model.switchCheckIn(to: next) }
                } label: {
                    HStack {
                        LineBadge(line: next.line, mode: next.mode, size: .small)
                        Text("Nächster um \(Formatting.clock(next.time)) nehmen")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Countdown(date: next.time, font: .subheadline)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 14))
                .tint(Palette.accent)
            }
        }
        .cardPadding()
        .glassCard(tint: Palette.delay)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: Status

    private func statusCard(_ checkIn: CheckIn) -> some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let now = context.date
            let live = model.tripLive
            let progress = TripProgress.compute(route: checkIn.route, at: now)
            let boarding = checkIn.boardingIndex
            let target = checkIn.targetIndex
            let riding = live?.phase == .riding
            let waiting = !riding && live?.phase != .arrived && (checkIn.departure.time > now || checkIn.boardedAt == nil)
            let nextIndex = riding ? live?.nextIndex : progress.nextIndex
            let overall = riding ? (live?.progress ?? 0) : progress.overall(from: boarding, to: target)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    LineBadge(line: checkIn.departure.line, mode: checkIn.departure.mode, size: .large)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(phaseTitle(live?.phase, waiting: waiting))
                            .font(.caption2.weight(.heavy))
                            .tracking(1)
                            .foregroundStyle(checkIn.departure.mode.tint)
                        Text(checkIn.departure.destination)
                            .font(.title3.weight(.bold))
                            .lineLimit(1)
                    }
                    Spacer()
                    gpsBadge(live)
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
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Palette.accent.gradient, in: .capsule)
                        }
                    }
                    HStack(spacing: 6) {
                        RealtimeDot(departure: checkIn.departure)
                        Text(checkIn.departure.realtimeExplanation)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if let next = nextIndex, next <= target, checkIn.route.indices.contains(next) {
                    let stop = checkIn.route[next]
                    let eta = riding ? (live?.nextStopETA ?? stop.arrival) : stop.arrival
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
                        if let eta { Countdown(date: eta, font: .title) }
                    }
                } else {
                    Text(live?.phase == .arrived ? "Angekommen – du kannst auschecken." : "Ziel erreicht – du kannst auschecken.")
                        .font(.headline)
                }

                if !checkIn.route.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: overall)
                            .tint(checkIn.departure.mode.tint)
                            .animation(.smooth, value: overall)
                        HStack {
                            Text(checkIn.route[boarding].name)
                            Spacer()
                            if let targetStop = checkIn.targetStop {
                                let arrival = riding ? (live?.targetETA ?? targetStop.arrival) : targetStop.arrival
                                Text("\(targetStop.name)\(arrival.map { " · " + Formatting.clock($0) } ?? "")")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }

                if riding, let live {
                    HStack(spacing: 14) {
                        if let text = live.deltaText {
                            Label(text, systemImage: (live.deltaMinutes ?? 0) > 0 ? "tortoise.fill" : ((live.deltaMinutes ?? 0) < 0 ? "hare.fill" : "checkmark.circle.fill"))
                        }
                        if let distance = live.distanceToTarget, distance > 0 {
                            Label(Formatting.distance(distance), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        }
                        if let speed = live.speed, speed > 1 {
                            Label("\(Int((speed * 3.6).rounded())) km/h", systemImage: "speedometer")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }

                if checkIn.exitStopID == nil, !checkIn.route.isEmpty {
                    Label("Tippe bei einem Halt auf die Glocke – Abfahrt weckt dich \(model.settings.exitAlertMinutes) Min vorher, nachgeführt per GPS.", systemImage: "bell.badge")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let exitID = checkIn.exitAlarmID, let alarm = model.alarms.first(where: { $0.id == exitID }) {
                    Button {
                        model.alarmDraft = AlarmDraft(alarm: alarm, isNew: false)
                    } label: {
                        Label(alarm.firedAt != nil ? "Ausstiegs-Wecker hat geklingelt"
                              : "Ausstiegs-Wecker \(alarm.fireDate.map { "um " + Formatting.clock($0) } ?? "aktiv") · \(alarm.leadMinutes) Min vorher",
                              systemImage: "bell.badge.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.accent)
                }
            }
            .padding(18)
            .glassCard(cornerRadius: 26, tint: checkIn.departure.mode.tint)
        }
    }

    private func phaseTitle(_ phase: TripLive.Phase?, waiting: Bool) -> String {
        switch phase {
        case .riding: "UNTERWEGS"
        case .missed: "VERPASST?"
        case .arrived: "ANGEKOMMEN"
        default: waiting ? "WARTEN AUF ABFAHRT" : "UNTERWEGS"
        }
    }

    @ViewBuilder
    private func gpsBadge(_ live: TripLive?) -> some View {
        if model.settings.gpsTracking, let live, live.phase == .riding {
            HStack(spacing: 4) {
                Image(systemName: "location.fill")
                Text("iPhone-GPS")
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(Palette.live)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Palette.live.opacity(0.15), in: .capsule)
        } else {
            LiveDot()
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
