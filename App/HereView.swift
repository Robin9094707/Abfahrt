import MapKit
import SwiftUI
import UIKit

/// Startbildschirm: Haltestelle, an der du stehst, und was dort als Nächstes fährt.
struct HereView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if model.checkIn == nil {
                            NavigationLink {
                                RideScanView()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "location.viewfinder").font(.title2).foregroundStyle(Palette.accent)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Meine Fahrt erkennen").font(.headline)
                                        Text("Schon unterwegs? Bis zu 60 Sekunden scannen.")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.cardPadding().glassCard(tint: Palette.accent)
                            }.buttonStyle(.plain)
                        }
                        content
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .refreshable { await refresh(force: true) }
            }
            .navigationTitle("Abfahrt")
            .toolbar { toolbar }
            .appDestinations()
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    NavigationPill()
                    TripPill()
                }
            }
        }
        .task(id: model.hereStopID) { await autoRefresh() }
    }

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        switch model.herePhase {
        case .needsPermission:
            StateCard(
                symbol: "location.circle.fill",
                title: "Was fährt hier gleich?",
                message: "Erlaube den Standort, dann zeigt Abfahrt sofort die Haltestelle, an der du stehst – mit allen Abfahrten und deinem Steig.",
                actionTitle: "Standort freigeben",
                action: { model.location.requestPermission() },
                secondaryTitle: "Haltestelle suchen",
                secondaryAction: { model.selectedTab = .search }
            )
            mineShortcut
        case .denied:
            StateCard(
                symbol: "location.slash.fill",
                title: "Standort ist aus",
                message: "Ohne Standort kann Abfahrt die nächste Haltestelle nicht erkennen. Du kannst ihn in den Einstellungen erlauben oder Haltestellen suchen.",
                tint: Palette.delay,
                actionTitle: "Einstellungen öffnen",
                action: {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                },
                secondaryTitle: "Haltestelle suchen",
                secondaryAction: { model.selectedTab = .search }
            )
            mineShortcut
        case .failed(let message) where model.hereStop == nil:
            StateCard(
                symbol: "wifi.exclamationmark",
                title: "VRR nicht erreichbar",
                message: message,
                tint: Palette.delay,
                actionTitle: "Erneut versuchen",
                action: { model.retryHere() }
            )
        case .noStops:
            StateCard(
                symbol: "mappin.slash",
                title: "Keine Haltestelle in der Nähe",
                message: "Im Umkreis von 3 km wurde keine VRR-Haltestelle gefunden.",
                actionTitle: "Haltestelle suchen",
                action: { model.selectedTab = .search }
            )
        default:
            if let stop = model.hereStop {
                StopHeader(stop: stop, isHere: true)
                if model.nearbyStops.count > 1 { stopSwitcher }
                StopMessagesBanner(stop: stop)
                BoardSection(stop: stop, here: true)
                    .id(stop.id)
                nearbyOthers(excluding: stop)
            } else {
                locating
            }
        }
    }

    private var locating: some View {
        VStack(spacing: 18) {
            ZStack {
                ForEach(0..<3) { ring in
                    RadarRing(delay: Double(ring) * 0.6)
                }
                Image(systemName: "location.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 66, height: 66)
                    .background(Palette.accent.gradient, in: .circle)
                    .shadow(color: Palette.accent.opacity(0.5), radius: 16)
            }
            .frame(height: 190)
            Text(model.herePhase == .searching ? "Suche Haltestellen in deiner Nähe …" : "Bestimme deinen Standort …")
                .font(.headline)
                .contentTransition(.opacity)
            Text("Gleich siehst du, was hier als Nächstes fährt.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .glassCard(cornerRadius: 28)
    }

    @ViewBuilder
    private var mineShortcut: some View {
        if !model.myStops.isEmpty {
            Button {
                model.selectedTab = .mine
            } label: {
                Label("Zu deinen angepinnten Linien", systemImage: "pin.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
    }

    // MARK: Haltestellen-Wechsler

    private var stopSwitcher: some View {
        ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.nearbyStops.prefix(8)) { stop in
                        let selected = stop.id == model.hereStopID
                        Button {
                            withAnimation(.smooth) { model.selectHereStop(stop, byUser: true) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stop.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                if let distance = stop.distanceText {
                                    Label(distance, systemImage: "figure.walk")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                                }
                            }
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                        }
                        .buttonStyle(.pressable)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(selected ? AnyShapeStyle(Palette.accent.gradient) : AnyShapeStyle(Surface.raised))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(selected ? Color.clear : Surface.stroke, lineWidth: 0.5)
                        )
                    }
                }
                .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: model.hereStopID)
    }

    // MARK: Weitere Haltestellen

    @ViewBuilder
    private func nearbyOthers(excluding stop: Stop) -> some View {
        let others = model.nearbyStops.filter { $0.id != stop.id }.prefix(5)
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Weitere Haltestellen", symbol: "mappin.and.ellipse")
                ForEach(others) { other in
                    NavigationLink(value: other) {
                        StopPreviewCard(stop: other)
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { model.showSettings = true } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Einstellungen")
        }
        ToolbarItem(placement: .topBarLeading) {
            Button { model.showMessages = true } label: {
                Image(systemName: model.relevantMessages.contains(where: \.isHighPriority) ? "exclamationmark.bubble.fill" : "exclamationmark.bubble")
            }
            .accessibilityLabel("Meldungen")
        }
        ToolbarItem(placement: .topBarTrailing) {
            if model.stopPinnedByUser {
                Button {
                    withAnimation(.smooth) { model.resetToNearestStop() }
                } label: {
                    Image(systemName: "location.fill")
                }
                .accessibilityLabel("Zur nächsten Haltestelle")
            } else {
                Button {
                    Task { await refresh(force: true) }
                } label: {
                    if let stop = model.hereStop, model.board(for: stop).isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .accessibilityLabel("Aktualisieren")
            }
        }
    }

    // MARK: Aktualisierung

    private func refresh(force: Bool) async {
        if force, let point = model.location.point {
            await model.refreshNearby(around: point, force: true)
        } else if model.location.point == nil {
            model.retryHere()
        }
        if let stop = model.hereStop { await model.loadBoard(for: stop) }
    }

    private func autoRefresh() async {
        while !Task.isCancelled {
            if scenePhase == .active, let stop = model.hereStop, model.isBoardStale(stop) {
                await model.loadBoard(for: stop)
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }
}

// MARK: - Radar-Animation

private struct RadarRing: View {
    let delay: Double
    @State private var animate = false

    var body: some View {
        Circle()
            .stroke(Palette.accent.opacity(0.5), lineWidth: 2)
            .frame(width: 66, height: 66)
            .scaleEffect(animate ? 2.8 : 1)
            .opacity(animate ? 0 : 0.9)
            .onAppear {
                withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false).delay(delay)) {
                    animate = true
                }
            }
    }
}

// MARK: - Kopf der Haltestelle

struct StopHeader: View {
    @Environment(AppModel.self) private var model
    let stop: Stop
    var isHere = false
    @State private var showWalk = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: stop.primaryMode.symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(stop.primaryMode.tint.gradient, in: .rect(cornerRadius: 17, style: .continuous))
                    .shadow(color: stop.primaryMode.tint.opacity(0.35), radius: 10, y: 4)

                VStack(alignment: .leading, spacing: 3) {
                    if isHere {
                        Text(model.stopPinnedByUser ? "AUSGEWÄHLT" : "DU BIST HIER")
                            .font(.caption2.weight(.heavy))
                            .tracking(1.2)
                            .foregroundStyle(Palette.accent)
                    }
                    Text(stop.name)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.opacity)
                    HStack(spacing: 10) {
                        if let locality = stop.subtitle {
                            Text(locality)
                        }
                        if let distance = stop.distanceText, let minutes = stop.walkingMinutes {
                            Label("\(distance) · \(minutes) Min", systemImage: "figure.walk")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    model.toggleFavorite(stop)
                } label: {
                    Image(systemName: model.isFavorite(stop) ? "star.fill" : "star")
                        .font(.title3)
                        .foregroundStyle(model.isFavorite(stop) ? Color.yellow : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 40, height: 40)
                        .background(Surface.raised, in: .circle)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(model.isFavorite(stop) ? "Favorit entfernen" : "Als Favorit merken")
            }

            HStack(spacing: 8) {
                ForEach(stop.modes.prefix(4), id: \.self) { mode in
                    Image(systemName: mode.symbol)
                        .font(.caption)
                        .foregroundStyle(mode.tint)
                        .frame(width: 26, height: 26)
                        .background(mode.tint.opacity(0.14), in: .circle)
                }
                Spacer()
                let arrival = model.arrivalAlarm(for: stop)
                Button {
                    model.alarmDraft = model.draftArrivalAlarm(for: stop)
                } label: {
                    Label(arrival == nil ? "Wecker" : "Wecker an", systemImage: arrival == nil ? "bell" : "bell.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(arrival == nil ? Color.primary : Palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .chipBackground(selected: false)
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Weckt dich, kurz bevor du an dieser Haltestelle bist")
                if let coordinate = stop.coordinate, (stop.distance ?? 0) > 60 {
                    Button {
                        showWalk = true
                    } label: {
                        Label("Hinlaufen", systemImage: "figure.walk")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .chipBackground(selected: true)
                    }
                    .buttonStyle(.pressable)
                    .sheet(isPresented: $showWalk) {
                        WalkingRouteView(title: stop.name, subtitle: stop.subtitle, coordinate: coordinate)
                            .environment(model)
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 26, tint: stop.primaryMode.tint)
    }
}

// MARK: - Vorschau weiterer Haltestellen

struct StopPreviewCard: View {
    @Environment(AppModel.self) private var model
    let stop: Stop

    var body: some View {
        let departures = Array(model.board(for: stop).departures.filter { !model.boardPreferences.hidden.contains($0.boardMode) }.prefix(3))
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.name).font(.headline).lineLimit(1)
                    if let distance = stop.distanceText {
                        Label(distance, systemImage: "figure.walk")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            if departures.isEmpty {
                Text(model.board(for: stop).isLoading ? "Lade Abfahrten …" : "Tippen für Abfahrten")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    ForEach(departures) { departure in
                        HStack(spacing: 6) {
                            LineBadge(line: departure.line, mode: departure.mode, size: .small)
                            Countdown(date: departure.time, cancelled: departure.isCancelled, font: .subheadline)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }
}

// MARK: - Navigationsziele

extension View {
    func appDestinations() -> some View {
        navigationDestination(for: Departure.self) { departure in
            DepartureDetailView(departure: departure)
        }
        .navigationDestination(for: Stop.self) { stop in
            StopView(stop: stop)
        }
    }
}

// MARK: - Fahrt-Pill

/// Schwebende Anzeige der eingecheckten Fahrt.
struct TripPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let checkIn = model.checkIn {
            Button {
                model.showTrip = true
            } label: {
                HStack(spacing: 12) {
                    LineBadge(line: checkIn.departure.line, mode: checkIn.departure.mode)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Eingecheckt · \(checkIn.departure.destination)")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 10)) { context in
                            Text(statusLine(checkIn, now: context.date))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(checkIn.departure.mode.tint.opacity(0.2)).interactive(), in: .capsule)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func statusLine(_ checkIn: CheckIn, now: Date) -> String {
        if let live = model.tripLive {
            switch live.phase {
            case .missed:
                return "Bus verpasst? Tippe für die nächste Fahrt"
            case .riding:
                if let target = checkIn.targetStop, let eta = live.targetETA {
                    return "\(target.name) \(Formatting.countdown(eta, from: now) == "jetzt" ? "jetzt" : "in " + Formatting.countdown(eta, from: now)) · GPS"
                }
            case .arrived:
                return "Angekommen"
            case .waiting:
                break
            }
        }
        if checkIn.departure.time > now {
            return "Abfahrt in \(Formatting.countdown(checkIn.departure.time, from: now))"
                + (checkIn.departure.platformText.map { " · \($0)" } ?? "")
        }
        if let target = checkIn.targetStop, let arrival = target.arrival {
            return "\(target.name) \(Formatting.countdown(arrival, from: now) == "jetzt" ? "jetzt" : "in " + Formatting.countdown(arrival, from: now))"
        }
        return "Unterwegs"
    }
}
