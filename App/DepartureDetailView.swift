import MapKit
import SwiftUI

struct DepartureDetailView: View {
    @Environment(AbfahrtModel.self) private var model
    let initialDeparture: Departure

    @State private var departure: Departure
    @State private var leadMinutes: Int
    @State private var isRefreshing = false
    @State private var alertTitle = ""
    @State private var alertMessage: String?
    @State private var showRouteMap = false

    init(initialDeparture: Departure) {
        self.initialDeparture = initialDeparture
        _departure = State(initialValue: initialDeparture)
        _leadMinutes = State(initialValue: 5)
    }

    var body: some View {
        ZStack {
            AbfahrtBackground()
            ScrollView {
                LazyVStack(spacing: 14) {
                    hero
                    timingCard
                    actionCard
                    if !departure.messages.isEmpty { disruptionCard }
                    routeCard
                    detailsCard
                    disclaimer
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .refreshable { await refresh() }
        }
        .navigationTitle(departure.line)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: departure.shareText) {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.glass)
            }
        }
        .task {
            leadMinutes = model.settings.defaultReminderLeadMinutes
            await refresh()
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { alertMessage = nil }
        } message: { Text(alertMessage ?? "") }
    }

    private var hero: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    LineBadge(line: departure.line, mode: departure.mode)
                    Spacer()
                    if departure.isCancelled {
                        StatusPill(text: "Fahrt fällt aus", color: .red, symbol: "xmark.octagon.fill")
                    } else if departure.isRealtime {
                        LivePulse()
                    } else {
                        StatusPill(text: "Fahrplan", color: .secondary, symbol: "clock")
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Richtung").font(.caption).foregroundStyle(.secondary)
                    Text(departure.destination)
                        .font(.largeTitle.bold())
                        .minimumScaleFactor(0.72)
                        .lineLimit(3)
                }
                Label(departure.stop.displayName, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private var timingCard: some View {
        GlassCard {
            VStack(spacing: 15) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Abfahrt").font(.caption).foregroundStyle(.secondary)
                        Text(departure.effectiveTime.abfahrtTime)
                            .font(.system(size: 42, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .strikethrough(departure.isCancelled, color: .red)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 5) {
                        DepartureCountdown(date: departure.effectiveTime)
                            .font(.title2.bold())
                        status
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    detailTile(
                        title: "Plan",
                        value: departure.plannedTime.abfahrtTime,
                        symbol: "calendar"
                    )
                    detailTile(
                        title: "Gleis / Steig",
                        value: departure.platformText ?? "Nicht gemeldet",
                        symbol: "signpost.right"
                    )
                    detailTile(
                        title: "Echtzeit",
                        value: departure.isRealtime ? "Ja" : "Nein",
                        symbol: departure.isRealtime ? "dot.radiowaves.left.and.right" : "clock"
                    )
                }

                if departure.hasPlatformChange {
                    Divider()
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.swap")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gleis-/Steigwechsel").font(.subheadline.bold())
                            Text("Statt \(departure.plannedPlatformText ?? "der Planung") jetzt \(departure.platformText ?? "anderen Abfahrtsort")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private var actionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Fahrt begleiten", subtitle: "AlarmKit, Lock Screen und Dynamic Island")

                HStack(spacing: 10) {
                    Menu {
                        ForEach([2, 5, 10, 15, 30], id: \.self) { value in
                            Button {
                                leadMinutes = value
                                model.settings.defaultReminderLeadMinutes = value
                                model.saveSettings()
                            } label: {
                                if leadMinutes == value {
                                    Label("\(value) Min vorher", systemImage: "checkmark")
                                } else {
                                    Text("\(value) Min vorher")
                                }
                            }
                        }
                    } label: {
                        Label("\(leadMinutes) Min", systemImage: "alarm")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)

                    if let reminder = activeReminder {
                        Button(role: .destructive) {
                            model.cancelReminder(reminder)
                        } label: {
                            Label("Alarm löschen", systemImage: "alarm.waves.left.and.right.slash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            Task { await scheduleReminder() }
                        } label: {
                            Label("Alarm stellen", systemImage: "alarm.waves.left.and.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(departure.isCancelled)
                    }
                }

                if model.liveActivityService.activeDepartureIDs.contains(departure.id) {
                    Button(role: .destructive) {
                        Task { await model.liveActivityService.end(departureID: departure.id) }
                    } label: {
                        Label("Live Activity beenden", systemImage: "stop.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                } else {
                    Button {
                        Task { await startLiveActivity() }
                    } label: {
                        Label("In Dynamic Island begleiten", systemImage: "dynamic.island")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(departure.mode.tintColor)
                    .disabled(departure.isCancelled)
                }

                Text("Der Countdown läuft systemweit weiter. Verspätungsänderungen werden aktualisiert, wenn iOS der App Laufzeit gibt oder du Abfahrt öffnest.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var disruptionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Hinweise zur Fahrt", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                ForEach(departure.messages) { message in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(message.title).font(.subheadline.bold())
                        if let detail = message.detail {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var routeCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionHeader(
                        title: "Fahrtverlauf",
                        subtitle: isRefreshing && departure.route.isEmpty
                            ? "Komplette Haltefolge wird geladen …"
                            : departure.route.isEmpty
                                ? "Keine vollständige Sequenz verfügbar"
                                : "\(departure.route.count) Halte · inklusive Live-Zeiten"
                    )
                    if routeCoordinates.count >= 2 {
                        Button { withAnimation(.snappy) { showRouteMap.toggle() } } label: {
                            Image(systemName: showRouteMap ? "list.bullet" : "map")
                        }
                        .buttonStyle(.glass)
                    }
                }

                if showRouteMap, routeCoordinates.count >= 2 {
                    routeMap
                } else if isRefreshing, departure.route.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView().tint(.cyan)
                        Text("Fahrtverlauf und Zwischenhalte laden …")
                            .font(.subheadline.bold())
                    }
                    .padding(.vertical, 12)
                } else if departure.route.isEmpty {
                    ContentUnavailableView(
                        "Fahrtfolge nicht geliefert",
                        systemImage: "point.bottomleft.forward.to.point.topright.scurvepath",
                        description: Text("Der VRR-Server hat für diese einzelne Abfahrt keine komplette Haltestellenfolge mitgesendet.")
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(departure.route.enumerated()), id: \.element.id) { index, stop in
                            routeStop(stop, index: index, total: departure.route.count)
                        }
                    }
                }
            }
        }
    }

    private var routeMap: some View {
        Map(initialPosition: .region(routeRegion)) {
            MapPolyline(coordinates: routeCoordinates)
                .stroke(departure.mode.tintColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            ForEach(departure.route) { stop in
                if let coordinate = stop.coordinate {
                    Marker(stop.name, coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))
                        .tint(stop.name == departure.stop.displayName ? .cyan : departure.mode.tintColor)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .frame(height: 320)
        .clipShape(.rect(cornerRadius: 18))
    }

    private var detailsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Fahrtdetails").font(.headline)
                infoRow("Verkehrsmittel", departure.mode.title, symbol: departure.mode.symbol)
                infoRow("Linie", departure.lineName ?? departure.line, symbol: "number")
                if let origin = departure.origin {
                    infoRow("Start der Fahrt", origin, symbol: "point.bottomleft.filled.forward.to.point.topright.scurvepath")
                }
                infoRow("Fahrtziel", departure.destination, symbol: "flag.checkered")
                if let trainNumber = departure.trainNumber {
                    infoRow("Fahrzeug-/Zugnummer", trainNumber, symbol: "number.square")
                }
                infoRow("Betreiber", departure.operatorName ?? "Nicht angegeben", symbol: "building.2")
                infoRow("Datenstatus", departure.isRealtime ? "Echtzeitüberwacht" : "Nur Soll-Fahrplan", symbol: "dot.radiowaves.left.and.right")
                if let occupancy = departure.occupancyText {
                    infoRow("Auslastung", occupancy, symbol: "person.3")
                }
                if let platform = departure.platformText {
                    infoRow("Abfahrtsort", platform, symbol: "signpost.right.fill")
                }
                if departure.hasPlatformChange, let plannedPlatform = departure.plannedPlatformText {
                    infoRow("Ursprünglich geplant", plannedPlatform, symbol: "arrow.triangle.swap")
                }
            }
        }
    }

    private var disclaimer: some View {
        Text("Echtzeit- und Fahrplandaten des VRR · Die tatsächliche Betriebslage kann abweichen.")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
    }

    @ViewBuilder
    private var status: some View {
        if departure.isCancelled {
            StatusPill(text: "Ausfall", color: .red, symbol: "xmark.octagon.fill")
        } else if departure.delayMinutes > 0 {
            StatusPill(text: "+\(departure.delayMinutes) Minuten", color: .orange, symbol: "clock.badge.exclamationmark")
        } else if departure.isRealtime {
            StatusPill(text: "Pünktlich", color: .green, symbol: "checkmark.circle.fill")
        }
    }

    private func detailTile(title: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: symbol).foregroundStyle(.cyan)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoRow(_ title: String, _ value: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(title, systemImage: symbol).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func routeStop(_ stop: JourneyStop, index: Int, total: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle()
                    .fill(index == 0 || index == total - 1 ? departure.mode.tintColor : Color(uiColor: .systemBackground))
                    .stroke(departure.mode.tintColor, lineWidth: 3)
                    .frame(width: 15, height: 15)
                if index < total - 1 {
                    Rectangle().fill(departure.mode.tintColor.opacity(0.55)).frame(width: 3, height: 44)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(stop.name)
                    .font(.subheadline.bold())
                    .foregroundStyle(isCurrent(stop) ? departure.mode.tintColor : .primary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    if let time = stop.effectiveTime { Text(time.abfahrtTime).monospacedDigit() }
                    if let platform = routePlatformText(stop.platform) { Text(platform) }
                    if let delay = stop.delayMinutes, delay > 0 {
                        Text("+\(delay) Min").foregroundStyle(.orange)
                    }
                    if stop.isCancelled { Text("Ausfall").foregroundStyle(.red) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var activeReminder: DepartureReminder? {
        model.reminders.first(where: { $0.departureID == departure.id && $0.departureDate > .now })
    }

    private var routeCoordinates: [CLLocationCoordinate2D] {
        departure.route.compactMap { stop in
            stop.coordinate.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        }
    }

    private var routeRegion: MKCoordinateRegion {
        let coordinates = routeCoordinates
        guard let first = coordinates.first else {
            return MKCoordinateRegion(center: .init(latitude: 51.43, longitude: 6.77), latitudinalMeters: 5_000, longitudinalMeters: 5_000)
        }
        let minLat = coordinates.map(\.latitude).min() ?? first.latitude
        let maxLat = coordinates.map(\.latitude).max() ?? first.latitude
        let minLon = coordinates.map(\.longitude).min() ?? first.longitude
        let maxLon = coordinates.map(\.longitude).max() ?? first.longitude
        return MKCoordinateRegion(
            center: .init(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: .init(latitudeDelta: max(0.01, (maxLat - minLat) * 1.35), longitudeDelta: max(0.01, (maxLon - minLon) * 1.35))
        )
    }

    private func scheduleReminder() async {
        _ = await NotificationService.requestAuthorization()
        do {
            let reminder = try await model.alarmService.schedule(departure: departure, leadMinutes: leadMinutes)
            model.addReminder(reminder)
            model.haptic(.success)
            alertTitle = "Alarm gestellt"
            alertMessage = "Abfahrt erinnert dich um \(reminder.fireDate.abfahrtTime) Uhr an \(departure.line) Richtung \(departure.destination)."
        } catch {
            model.haptic(.error)
            alertTitle = "Alarm nicht möglich"
            alertMessage = error.localizedDescription
        }
    }

    private func startLiveActivity() async {
        do {
            try await model.liveActivityService.startOrUpdate(departure)
            model.haptic(.success)
        } catch {
            model.haptic(.error)
            alertTitle = "Live Activity"
            alertMessage = error.localizedDescription
        }
    }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let board = try await model.departures(for: departure.stop)
            if let exact = board.first(where: { $0.id == departure.id })
                ?? board.first(where: {
                    $0.line == departure.line
                        && abs($0.plannedTime.timeIntervalSince(departure.plannedTime)) < 10 * 60
                }) {
                departure = exact
                do {
                    departure = try await model.details(for: exact)
                } catch {
                    DebugLogger.shared.log("Journey detail enrichment error: \(error)")
                }
            }
        } catch {
            DebugLogger.shared.log("Departure detail refresh error: \(error)")
        }
    }

    private func isCurrent(_ stop: JourneyStop) -> Bool {
        stop.id.hasPrefix(departure.stop.id + "|")
            || stop.name.localizedCaseInsensitiveContains(departure.stop.name)
    }

    private func routePlatformText(_ value: String?) -> String? {
        guard var value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if value.lowercased().hasPrefix("gl.") {
            value = String(value.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        if value.lowercased().hasPrefix("gleis") || value.lowercased().hasPrefix("steig") {
            return value
        }
        return "\(departure.mode.usesRailwayPlatform ? "Gleis" : "Steig") \(value)"
    }
}
