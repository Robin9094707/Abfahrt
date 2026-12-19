import MapKit
import SwiftUI

struct DepartureDetailView: View {
    @Environment(AppModel.self) private var model
    let initial: Departure

    @State private var route: [JourneyStop] = []
    @State private var loadingRoute = true
    @State private var walkTarget: WalkTarget?
    @State private var checkingIn = false
    @State private var follow = false
    @State private var street: StreetRoute?

    init(departure: Departure) {
        initial = departure
    }

    private var departure: Departure { model.latest(initial) }

    private var boardingIndex: Int {
        route.firstIndex(where: { $0.stopID == departure.stop.id })
            ?? route.firstIndex(where: { $0.name == departure.stop.name })
            ?? 0
    }

    var body: some View {
        ZStack {
            AmbientBackground(tint: departure.mode.tint)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero
                    actions
                    if !allMessages.isEmpty { messages }
                    mapCard
                    timeline
                    following
                    facts
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await reload() }
        }
        .navigationTitle("\(departure.line) → \(departure.destination)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: departure.shareText) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .sheet(item: $walkTarget) { target in
            WalkingRouteView(title: target.title, subtitle: target.subtitle, coordinate: target.coordinate)
                .environment(model)
        }
        .task(id: initial.id) {
            await reload()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double(max(20, model.settings.refreshSeconds))))
                await reload()
            }
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                LineBadge(line: departure.line, mode: departure.mode, size: .large)
                VStack(alignment: .leading, spacing: 2) {
                    Text(departure.mode.title.uppercased())
                        .font(.caption2.weight(.heavy))
                        .tracking(1)
                        .foregroundStyle(departure.mode.tint)
                    Text(departure.destination)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ab \(departure.stop.name)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Countdown(date: departure.time, cancelled: departure.isCancelled, font: .system(size: 46))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        if departure.isRealtime && departure.delayMinutes != 0 && !departure.isCancelled {
                            Text(Formatting.clock(departure.plannedTime))
                                .strikethrough()
                                .foregroundStyle(.tertiary)
                        }
                        Text(Formatting.clock(departure.time))
                            .foregroundStyle(departure.statusColor)
                    }
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    statusPill
                }
            }

            if let platform = departure.platform {
                Divider().opacity(0.5)
                HStack(spacing: 12) {
                    Text(platform.label)
                        .font(.title2.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(.white)
                        .frame(minWidth: 46, minHeight: 46)
                        .padding(.horizontal, 4)
                        .background(departure.hasPlatformChange ? AnyShapeStyle(Palette.delay.gradient) : AnyShapeStyle(departure.mode.tint.gradient), in: .rect(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Abfahrt von \(departure.mode.platformWord) \(platform.label)")
                            .font(.headline)
                        if departure.hasPlatformChange, let planned = departure.plannedPlatformLabel {
                            Text("Geändert – geplant war \(departure.mode.platformWord) \(planned)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.delay)
                        } else if let distance = platformDistance {
                            Text("\(Formatting.distance(distance)) von dir entfernt")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let coordinate = platform.coordinate {
                        Button {
                            walkTarget = WalkTarget(
                                title: "\(departure.mode.platformWord) \(platform.label)",
                                subtitle: departure.stop.name,
                                coordinate: coordinate
                            )
                        } label: {
                            Image(systemName: "figure.walk")
                                .font(.headline)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.circle)
                        .tint(Palette.accent)
                        .accessibilityLabel("Zum Steig navigieren")
                    }
                }
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 26, tint: departure.mode.tint)
    }

    @ViewBuilder
    private var statusPill: some View {
        if departure.isCancelled {
            Pill(text: "Fällt aus", symbol: "xmark.octagon.fill", color: Palette.cancel)
        } else if !departure.isRealtime {
            Pill(text: "Fahrplan", symbol: "clock", color: .secondary)
        } else if departure.delayMinutes > 0 {
            Pill(text: "+\(departure.delayMinutes) Min", symbol: "tortoise.fill", color: Palette.delay)
        } else if departure.delayMinutes < 0 {
            Pill(text: "\(departure.delayMinutes) Min", symbol: "hare.fill", color: Palette.early)
        } else {
            HStack(spacing: 4) {
                LiveDot()
                Text("pünktlich")
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(Palette.live)
        }
    }

    private var platformDistance: Double? {
        guard let point = model.location.point, let coordinate = departure.platform?.coordinate else { return nil }
        return point.distance(to: coordinate)
    }

    // MARK: Aktionen

    private var isCheckedIn: Bool { model.checkIn?.departure.id == departure.id }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                if isCheckedIn {
                    model.showTrip = true
                } else {
                    Task {
                        checkingIn = true
                        if route.isEmpty { route = await model.route(for: departure) }
                        await model.startCheckIn(departure, route: route)
                        checkingIn = false
                    }
                }
            } label: {
                HStack {
                    if checkingIn {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: isCheckedIn ? "checkmark.circle.fill" : "figure.walk.arrival")
                            .symbolEffect(.bounce, value: isCheckedIn)
                    }
                    Text(isCheckedIn ? "Eingecheckt – Fahrt öffnen" : "Einchecken")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(departure.mode.tint)
            .disabled(departure.isCancelled || checkingIn)

            Text(departure.realtimeExplanation)
                .font(.caption)
                .foregroundStyle(departure.isRealtime ? departure.statusColor : .secondary)
                .frame(maxWidth: .infinity)

            Group {
                HStack(spacing: 10) {
                    actionButton(
                        title: model.isPinned(departure) ? "Angepinnt" : "Anpinnen",
                        symbol: model.isPinned(departure) ? "pin.fill" : "pin",
                        active: model.isPinned(departure)
                    ) {
                        model.togglePin(departure)
                    }

                    actionButton(
                        title: model.isTracking(departure) ? "Verfolgt" : "Live",
                        symbol: "iphone.gen3.radiowaves.left.and.right",
                        active: model.isTracking(departure)
                    ) {
                        Task { await model.toggleTracking(departure) }
                    }

                    reminderMenu
                }
            }
            Text(model.isPinned(departure)
                 ? "\(departure.line) Richtung \(departure.destination) steht in „Meine“ und oben auf der Tafel."
                 : "Anpinnen merkt sich \(departure.line) nur in Richtung \(departure.destination).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private func actionButton(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.title3)
                    .symbolEffect(.bounce, value: active)
                    .contentTransition(.symbolEffect(.replace))
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(active ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
        .buttonStyle(.pressable)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(active ? AnyShapeStyle(Palette.accent.gradient) : AnyShapeStyle(Surface.card))
        )
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Surface.stroke, lineWidth: 0.5))
    }

    private var reminderMenu: some View {
        let existing = model.departureAlarms(for: departure)
        return Menu {
            ForEach(existing) { alarm in
                Button {
                    model.alarmDraft = AlarmDraft(alarm: alarm, isNew: false)
                } label: {
                    Label("\(alarm.kindTitle) · \(alarm.fireDate.map(Formatting.clock) ?? "–")", systemImage: alarm.symbol)
                }
            }
            Button {
                model.alarmDraft = model.draftAlarm(kind: .departure, departure: departure)
            } label: {
                Label("Vor Abfahrt wecken", systemImage: "alarm")
            }
            Button {
                model.alarmDraft = model.draftAlarm(kind: .leave, departure: departure)
            } label: {
                Label("Wecken, wenn ich losgehen muss", systemImage: "figure.walk.departure")
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: existing.isEmpty ? "alarm" : "alarm.fill")
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                Text(existing.first?.fireDate.map(Formatting.clock) ?? "Wecker")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(existing.isEmpty ? Color.primary : Color.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(existing.isEmpty ? AnyShapeStyle(Surface.card) : AnyShapeStyle(Palette.accent.gradient))
            )
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Surface.stroke, lineWidth: 0.5))
        }
        .disabled(departure.isCancelled)
    }

    // MARK: Hinweise

    private var allMessages: [ServiceMessage] {
        var seen = Set<String>()
        return (departure.messages + model.messages(for: departure)).filter { seen.insert($0.id).inserted }
    }

    private var messages: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Hinweise & Störungen", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Palette.delay)
            ForEach(allMessages.prefix(8)) { message in
                MessageRow(message: message)
                if message.id != allMessages.prefix(8).last?.id { Divider().opacity(0.4) }
            }
        }
        .cardPadding()
        .glassCard(tint: Palette.delay)
    }

    // MARK: Weitere Fahrten

    @ViewBuilder
    private var following: some View {
        let next = model.followingDepartures(like: departure, limit: 4)
        if !next.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: "Danach", symbol: "clock.arrow.circlepath", detail: "\(departure.line) → \(departure.destination)")
                ForEach(next) { other in
                    NavigationLink(value: other) {
                        DepartureRow(departure: other)
                    }
                    .buttonStyle(.plain)
                }
            }
            .cardPadding()
            .glassCard()
        }
    }

    // MARK: Karte & Verlauf

    @ViewBuilder
    private var mapCard: some View {
        if route.contains(where: { $0.coordinate != nil }) {
            RouteMap(
                route: route,
                mode: departure.mode,
                boardingIndex: boardingIndex,
                platformCoordinate: departure.platform?.coordinate,
                followVehicle: follow,
                street: street,
                cancelled: departure.isCancelled
            )
            .frame(height: 280)
            .clipShape(.rect(cornerRadius: 28, style: .continuous))
            .overlay(alignment: .topLeading) {
                Label(positionSource, systemImage: "clock")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .padding(10)
            }
            .overlay(alignment: .bottomLeading) {
                if !departure.isCancelled {
                    Button {
                        follow.toggle()
                    } label: {
                        Label(follow ? "Übersicht" : "Fahrt folgen", systemImage: follow ? "map" : "scope")
                    }.buttonStyle(.glass).padding(10)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
    }

    @ViewBuilder
    private var timeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Fahrtverlauf", symbol: "point.topleft.down.to.point.bottomright.curvepath", detail: route.isEmpty ? nil : "\(max(0, route.count - boardingIndex - 1)) Halte")
            if loadingRoute && route.isEmpty {
                VStack(spacing: 0) { ForEach(0..<4, id: \.self) { _ in SkeletonRow() } }
            } else if route.isEmpty {
                Text("Für diese Fahrt liefert der VRR gerade keine Haltestellenfolge.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                StopTimeline(route: route, mode: departure.mode, boardingIndex: boardingIndex)
            }
        }
        .cardPadding()
        .glassCard()
        .animation(.smooth, value: route.count)
    }

    private var positionSource: String {
        if departure.isCancelled { return "Fahrt fällt aus" }
        let forecast = route.contains { $0.estimatedArrival != nil || $0.estimatedDeparture != nil }
        return forecast ? "Geschätzt · VRR-Prognose" : "Geschätzt · Fahrplan"
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let number = departure.trainNumber {
                fact("Zugnummer", [departure.trainType, number].compactMap { $0 }.joined(separator: " "), "number")
            }
            if let origin = departure.origin { fact("Start", origin, "flag") }
            if let name = departure.trainName ?? departure.lineName { fact("Name", name, "textformat") }
            if let operatorName = departure.operatorName { fact("Betreiber", operatorName, "building.2") }
            fact("Daten", departure.isRealtime ? "Echtzeit" : "Soll-Fahrplan", "dot.radiowaves.left.and.right")
            ForEach(Array((departure.serviceHints ?? []).enumerated()), id: \.offset) { _, hint in
                Label(hint, systemImage: "info.circle").font(.footnote)
            }
            Text("Daten: Verkehrsverbund Rhein-Ruhr · ohne Gewähr")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .cardPadding()
        .glassCard()
    }

    private func fact(_ title: String, _ value: String, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(title, systemImage: symbol).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .font(.subheadline)
    }

    // MARK: Laden

    private func reload() async {
        if model.isBoardStale(initial.stop) {
            await model.loadBoard(for: initial.stop)
        }
        let fresh = await model.route(for: departure)
        withAnimation(.smooth) {
            if !fresh.isEmpty { route = fresh }
            loadingRoute = false
        }
        if street == nil || street?.stopAlong.count != route.count, !route.isEmpty {
            let built = await model.streetRoute(for: departure, route: route)
            withAnimation(.smooth) { street = built }
        }
        if model.messagesUpdatedAt == nil { await model.loadMessages(force: false) }
    }
}
