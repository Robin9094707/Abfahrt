import CoreLocation
import Foundation
import MapKit
import SwiftUI
import WidgetKit

// MARK: - Zustand

/// Live-Zustand der Navigation, neu berechnet bei jedem GPS-Punkt und jeder Live-Aktualisierung.
struct NavState: Equatable {
    enum Phase: Equatable {
        /// Zu Fuß unterwegs (zur Haltestelle, beim Umstieg, zum Ziel).
        case walking
        /// An der Haltestelle, das Fahrzeug ist noch nicht da.
        case waiting
        /// Im Fahrzeug.
        case riding
        case arrived
    }

    var legIndex: Int
    var phase: Phase
    var position: GeoPoint?
    /// Position stammt von frischem GPS.
    var isGPS: Bool
    var legProgress: Double
    var progress: Double
    /// Verbleibende Meter im aktuellen Abschnitt.
    var legRemaining: Double?
    /// Index der nächsten Fußweg-Anweisung.
    var nextInstruction: Int?
    var instructionDistance: Double?
    /// Ende des aktuellen Abschnitts (Ausstieg, Ankunft an der Haltestelle).
    var legETA: Date?
    var arrivalETA: Date?
    /// Index in `leg.stops` des nächsten Halts (im Fahrzeug).
    var nextStopIndex: Int?
    var stopsRemaining: Int?
    /// Abweichung vom Fahrplan laut GPS (positiv = später).
    var scheduleDelta: TimeInterval?
    var offRoute: Bool
    var updatedAt: Date
}

/// Problem auf der Route: Ausfall, Anschluss weg, verpasst …
struct NavProblem: Identifiable, Equatable {
    enum Kind: Equatable {
        case cancelled
        case brokenTransfer
        case missed
        case late
        case platformChange
    }

    var id: String
    var kind: Kind
    var title: String
    var detail: String
    var legIndex: Int

    var isSevere: Bool { kind == .cancelled || kind == .brokenTransfer || kind == .missed }

    var symbol: String {
        switch kind {
        case .cancelled: "xmark.octagon.fill"
        case .brokenTransfer: "arrow.triangle.branch"
        case .missed: "figure.run"
        case .late: "clock.badge.exclamationmark.fill"
        case .platformChange: "arrow.left.arrow.right"
        }
    }
}

/// Fußweg mit Linie und Anweisungen (vom VRR oder neu berechnet über Apple Karten).
struct WalkGuide {
    var legIndex: Int
    var path: [GeoPoint]
    var instructions: [WalkInstruction]
    var instructionAlong: [Double]
    var isApple: Bool
    let routePath: RoutePath

    init(legIndex: Int, path: [GeoPoint], instructions: [WalkInstruction], isApple: Bool) {
        self.legIndex = legIndex
        self.path = path
        self.instructions = instructions
        self.isApple = isApple
        let routePath = RoutePath(path)
        self.routePath = routePath
        var cursor = 0.0
        var along: [Double] = []
        for instruction in instructions {
            if let coordinate = instruction.coordinate, let projection = routePath.project(coordinate), projection.offset < 60 {
                cursor = max(cursor, projection.along)
            }
            along.append(cursor)
            if instruction.coordinate == nil { cursor += instruction.distance }
        }
        instructionAlong = along
    }
}

/// Geometrie eines Fahrzeug-Abschnitts für die GPS-Projektion.
struct LegGeometry {
    let path: RoutePath
    let stopAlong: [Double]
}

extension TripLeg {
    /// Punkte für Karte und Projektion; ohne Linienverlauf die Halte als Gerade.
    var drawPath: [GeoPoint] {
        if path.count >= 2 { return path }
        let stopPoints = stops.compactMap(\.coordinate)
        if stopPoints.count >= 2 { return stopPoints }
        return [origin.coordinate, destination.coordinate].compactMap { $0 }
    }
}

// MARK: - Planung

extension AppModel {
    func setTripOptions(_ options: TripOptions) {
        tripOptions = options
        SharedStore.tripOptions = options
    }

    func planTrips() async {
        guard let destination = planDestination else { return }
        planGeneration += 1
        let generation = planGeneration
        planLoading = true
        planError = nil
        defer { if generation == planGeneration { planLoading = false } }
        if planOrigin.kind == .currentLocation || destination.kind == .currentLocation, location.point == nil {
            location.start()
            try? await Task.sleep(for: .seconds(1.5))
        }
        do {
            let journeys = try await client.trips(
                from: planOrigin,
                to: destination,
                currentLocation: location.freshPoint(maxAge: 600) ?? location.point,
                at: planDate,
                arriveBy: planArriveBy,
                options: tripOptions,
                count: 6
            )
            guard generation == planGeneration else { return }
            planResults = journeys
            if journeys.isEmpty { planError = "Keine Verbindung gefunden. Probiere andere Verkehrsmittel oder eine andere Zeit." }
        } catch is CancellationError {
        } catch {
            guard generation == planGeneration else { return }
            planResults = []
            planError = error.localizedDescription
        }
    }

    /// Frühere oder spätere Verbindungen nachladen.
    func loadMoreTrips(later: Bool) async {
        guard let destination = planDestination, !planResults.isEmpty, !planLoadingMore else { return }
        planLoadingMore = true
        defer { planLoadingMore = false }
        let reference: Date?
        if later {
            reference = planResults.compactMap(\.departure).max()?.addingTimeInterval(60)
        } else {
            reference = planResults.compactMap(\.departure).min()?.addingTimeInterval(-45 * 60)
        }
        guard let reference else { return }
        do {
            let journeys = try await client.trips(
                from: planOrigin,
                to: destination,
                currentLocation: location.freshPoint(maxAge: 600) ?? location.point,
                at: reference,
                arriveBy: false,
                options: tripOptions,
                count: 5
            )
            var seen = Set(planResults.map(\.id))
            let fresh = journeys.filter { seen.insert($0.id).inserted }
            planResults = (planResults + fresh).sorted { ($0.departure ?? .distantFuture) < ($1.departure ?? .distantFuture) }
        } catch {
            showToast(error.localizedDescription, symbol: "exclamationmark.triangle.fill")
        }
    }

    func swapPlanPlaces() {
        guard let destination = planDestination else { return }
        let origin = planOrigin
        planOrigin = destination
        planDestination = origin
    }

    func rememberPlace(_ place: Place) {
        guard place.kind != .currentLocation else { return }
        recentPlaces.removeAll { $0.id == place.id }
        recentPlaces.insert(place, at: 0)
        recentPlaces = Array(recentPlaces.prefix(10))
        SharedStore.recentPlaces = recentPlaces
    }

    func clearRecentPlaces() {
        recentPlaces = []
        SharedStore.recentPlaces = []
    }

    func savePlace(_ place: Place, label: String, symbol: String) {
        if let index = savedPlaces.firstIndex(where: { $0.place.id == place.id }) {
            savedPlaces[index].label = label
            savedPlaces[index].symbol = symbol
        } else {
            savedPlaces.append(SavedPlace(label: label, symbol: symbol, place: place))
        }
        SharedStore.savedPlaces = savedPlaces
        showToast("\(label) gespeichert", symbol: symbol)
        haptic(.success)
    }

    func deleteSavedPlace(_ saved: SavedPlace) {
        savedPlaces.removeAll { $0.id == saved.id }
        SharedStore.savedPlaces = savedPlaces
    }

    func moveSavedPlaces(from source: IndexSet, to destination: Int) {
        savedPlaces.move(fromOffsets: source, toOffset: destination)
        SharedStore.savedPlaces = savedPlaces
    }

    func isSaved(_ place: Place) -> Bool {
        savedPlaces.contains { $0.place.id == place.id }
    }

    /// Direkt zu einem Ort planen (z. B. aus einem Favoriten).
    func plan(to place: Place) {
        planDestination = place
        if planOrigin.id == place.id { planOrigin = .currentLocation }
        rememberPlace(place)
        selectedTab = .route
        Task { await planTrips() }
    }

    /// Plant zu einem Ort und startet sofort die schnellste Verbindung.
    func navigateDirectly(to place: Place) async {
        planOrigin = .currentLocation
        planDate = nil
        planArriveBy = false
        plan(to: place)
        while planLoading { try? await Task.sleep(for: .milliseconds(150)) }
        if let best = planResults.filter({ !$0.hasBrokenConnection && ($0.departure ?? .distantFuture) > Date().addingTimeInterval(-60) })
            .min(by: { ($0.arrival ?? .distantFuture) < ($1.arrival ?? .distantFuture) }) {
            await startNavigation(best)
        }
    }
}

// MARK: - Navigation starten/beenden

extension AppModel {
    var isNavigating: Bool { navigation != nil }

    var navJourney: Journey? { navigation?.journey }

    func startNavigation(_ journey: Journey) async {
        let session = NavigationSession(
            journey: journey,
            origin: planOrigin,
            destination: planDestination ?? Place.coordinate(
                journey.legs.last?.destination.coordinate ?? GeoPoint(latitude: 0, longitude: 0),
                name: journey.destinationName
            ),
            options: tripOptions,
            startedAt: .now,
            legIndex: 0,
            boardedLeg: nil
        )
        await activate(session)
        showNavigation = true
        haptic(.success)
        if let destination = planDestination { rememberPlace(destination) }
        _ = await AlarmService.authorize()
        _ = await NotificationService.requestAuthorization()
        if settings.gpsTracking { location.requestAlwaysPermission() }
        announceLegStart(force: true)
        Task { await refreshNavigation(force: true) }
    }

    private func activate(_ session: NavigationSession) async {
        cancelExitAlarm()
        navigation = session
        navProblems = []
        navAlternatives = []
        navAlerted = []
        navAnnounced = []
        navLegGeometry = [:]
        walkGuide = nil
        navOffRouteCount = 0
        navSmoothedDelta = nil
        navLastAlong = [:]
        navLastAnnouncedArrival = session.journey.arrival
        SharedStore.navigation = session
        location.start()
        updateBackgroundLocation()
        updateNavigation(with: location.current)
        await NavigationActivityService.start(session: session, state: navState, problems: navProblems)
    }

    func endNavigation() async {
        cancelExitAlarm()
        speech.stop()
        navigation = nil
        navState = nil
        navProblems = []
        navAlternatives = []
        walkGuide = nil
        navLegGeometry = [:]
        showNavigation = false
        showAlternatives = false
        SharedStore.navigation = nil
        updateBackgroundLocation()
        await NavigationActivityService.end()
    }

    func restoreNavigation() {
        guard let session = SharedStore.navigation else { return }
        if session.isExpired {
            SharedStore.navigation = nil
            Task { await NavigationActivityService.end() }
            return
        }
        navigation = session
        navLastAnnouncedArrival = session.journey.arrival
        updateNavigation(with: location.current)
    }

    private func saveNavigation() {
        SharedStore.navigation = navigation
    }

    /// Manuell weiter zum nächsten Abschnitt (z. B. ohne GPS).
    func advanceNavigationManually() {
        guard let session = navigation else { return }
        let leg = session.journey.legs[session.legIndex]
        if !leg.isWalk, session.boardedLeg != session.legIndex {
            navigation?.boardedLeg = session.legIndex
        } else {
            advanceLeg()
        }
        saveNavigation()
        updateNavigation(with: location.current)
        haptic(.success)
    }

    /// Bestätigt, dass man eingestiegen ist.
    func confirmBoarded() {
        guard let session = navigation else { return }
        navigation?.boardedLeg = session.legIndex
        saveNavigation()
        updateNavigation(with: location.current)
    }
}

// MARK: - Live-Berechnung

extension AppModel {
    private var walkSpeed: Double {
        switch navigation?.options.walkSpeed ?? .normal {
        case .slow: 1.05
        case .normal: 1.3
        case .fast: 1.55
        }
    }

    func handleNavigationLocation(_ location: CLLocation) {
        updateNavigation(with: location)
        if Date().timeIntervalSince(navLastRefresh) > (isActive ? 45 : 75) {
            Task { await refreshNavigation(force: false) }
        }
    }

    /// Wird regelmäßig vom Heartbeat aufgerufen.
    func tickNavigation() async {
        guard navigation != nil else { return }
        if let session = navigation, session.isExpired {
            await endNavigation()
            return
        }
        updateNavigation(with: location.current)
        if Date().timeIntervalSince(navLastRefresh) > 45 { await refreshNavigation(force: false) }
    }

    func legGeometry(_ index: Int) -> LegGeometry? {
        if let cached = navLegGeometry[index] { return cached }
        guard let leg = navigation?.journey.legs[safe: index] else { return nil }
        let points = leg.drawPath
        guard points.count >= 2 else { return nil }
        let path = RoutePath(points)
        var cursor = 0.0
        let stopAlong = leg.stops.map { stop -> Double in
            if let coordinate = stop.coordinate, let projection = path.project(coordinate, within: cursor...(path.length)) {
                cursor = projection.along
            }
            return cursor
        }
        let geometry = LegGeometry(path: path, stopAlong: stopAlong)
        navLegGeometry[index] = geometry
        return geometry
    }

    /// Berechnet den Navigationszustand neu.
    func updateNavigation(with location: CLLocation?) {
        guard let session = navigation, session.journey.legs.indices.contains(session.legIndex) else {
            if navigation != nil {
                navState = NavState(legIndex: max(0, (navigation?.journey.legs.count ?? 1) - 1), phase: .arrived, position: nil, isGPS: false,
                                    legProgress: 1, progress: 1, legRemaining: 0, nextInstruction: nil, instructionDistance: nil,
                                    legETA: navigation?.journey.arrival, arrivalETA: navigation?.journey.arrival, nextStopIndex: nil,
                                    stopsRemaining: nil, scheduleDelta: nil, offRoute: false, updatedAt: .now)
            }
            return
        }
        let journey = session.journey
        let index = session.legIndex
        let leg = journey.legs[index]
        let now = Date()

        var fix: (point: GeoPoint, accuracy: Double, speed: Double)?
        if settings.gpsTracking, let location, now.timeIntervalSince(location.timestamp) < 45, location.horizontalAccuracy >= 0,
           location.horizontalAccuracy < 80 {
            fix = (GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
                   location.horizontalAccuracy, max(0, location.speed))
        }

        var state = NavState(
            legIndex: index, phase: .walking, position: fix?.point, isGPS: fix != nil,
            legProgress: 0, progress: 0, legRemaining: nil, nextInstruction: nil, instructionDistance: nil,
            legETA: leg.arrival, arrivalETA: journey.arrival, nextStopIndex: nil, stopsRemaining: nil,
            scheduleDelta: nil, offRoute: false, updatedAt: now
        )

        if leg.isWalk {
            state.phase = .walking
            updateWalking(&state, leg: leg, index: index, fix: fix, journey: journey)
        } else if session.boardedLeg == index {
            state.phase = .riding
            updateRiding(&state, leg: leg, index: index, fix: fix)
        } else {
            state.phase = .waiting
            updateWaiting(&state, leg: leg, index: index, fix: fix)
        }

        // Nach einem Wechsel des Abschnitts gleich neu berechnen.
        if let current = navigation, current.legIndex != index || current.boardedLeg != session.boardedLeg {
            saveNavigation()
            updateNavigation(with: location)
            return
        }

        // Ankunftszeit: Verspätung des aktuellen Abschnitts auf den Rest übertragen, wenn kein Umstieg mehr folgt.
        if let legETA = state.legETA, let plannedEnd = leg.arrival {
            let shift = legETA.timeIntervalSince(plannedEnd)
            let followingTransit = journey.legs[(index + 1)...].contains { !$0.isWalk }
            if !followingTransit, let arrival = journey.arrival {
                state.arrivalETA = arrival.addingTimeInterval(shift)
            }
        }
        state.progress = overallProgress(journey: journey, index: index, legProgress: state.legProgress)
        if state != navState { navState = state }
        evaluateLocalProblems(state: state, journey: journey)
        updateNavigationActivity(force: false)
    }

    private func overallProgress(journey: Journey, index: Int, legProgress: Double) -> Double {
        guard let start = journey.departure, let end = journey.arrival, end > start else { return 0 }
        let leg = journey.legs[index]
        guard let legStart = leg.departure, let legEnd = leg.arrival else { return 0 }
        let position = legStart.addingTimeInterval(max(0, legEnd.timeIntervalSince(legStart)) * legProgress)
        return min(1, max(0, position.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }

    private func updateWalking(_ state: inout NavState, leg: TripLeg, index: Int, fix: (point: GeoPoint, accuracy: Double, speed: Double)?, journey: Journey) {
        let guide = currentWalkGuide(for: index, leg: leg)
        guard let fix, let guide, guide.routePath.length > 0 else {
            // Ohne GPS: nach Zeit.
            if let start = leg.departure, let end = leg.arrival, end > start {
                state.legProgress = min(1, max(0, Date().timeIntervalSince(start) / end.timeIntervalSince(start)))
            }
            state.nextInstruction = guide?.instructions.isEmpty == false ? 0 : nil
            if fix == nil, let end = leg.arrival, Date() > end.addingTimeInterval(90), index + 1 < journey.legs.count {
                // Zeitbasiert weiter, damit Countdown und Live-Aktivität stimmen.
                advanceLeg()
            }
            return
        }
        let previous = navLastAlong[index] ?? 0
        guard let projection = guide.routePath.project(fix.point) else { return }
        let along = max(projection.along, previous - 60)
        navLastAlong[index] = along
        let length = guide.routePath.length
        let remaining = max(0, length - along)
        state.legRemaining = remaining
        state.legProgress = length > 0 ? min(1, along / length) : 1
        state.legETA = Date().addingTimeInterval(remaining / walkSpeed)

        // Vom Weg abgekommen → neu berechnen (Apple Karten).
        let offLimit = max(35, fix.accuracy * 1.4)
        if projection.offset > offLimit {
            navOffRouteCount += 1
            state.offRoute = navOffRouteCount >= 3
            if navOffRouteCount >= 3, Date().timeIntervalSince(navLastReroute) > 25,
               let target = leg.destination.coordinate ?? guide.path.last {
                navLastReroute = .now
                let from = fix.point
                Task { await reroute(index: index, from: from, to: target) }
            }
        } else {
            navOffRouteCount = 0
        }

        // Nächste Anweisung.
        if let next = guide.instructionAlong.indices.first(where: { guide.instructionAlong[$0] > along + 4 }) {
            state.nextInstruction = next
            state.instructionDistance = guide.instructionAlong[next] - along
            announceWalkInstruction(guide.instructions[next], index: next, leg: index, distance: guide.instructionAlong[next] - along)
        } else {
            state.nextInstruction = guide.instructions.indices.last
            state.instructionDistance = remaining
        }

        // Ziel des Fußwegs erreicht?
        let target = leg.destination.coordinate ?? guide.path.last
        let distanceToTarget = target.map { fix.point.distance(to: $0) } ?? remaining
        if remaining < 18 || distanceToTarget < max(18, min(35, fix.accuracy)) {
            advanceLeg()
            return
        }

        // Schon im nächsten Fahrzeug? (GPS schlecht an der Haltestelle.)
        if index + 1 < journey.legs.count, !journey.legs[index + 1].isWalk, detectBoarding(leg: journey.legs[index + 1], index: index + 1, fix: fix) {
            navigation?.legIndex = index + 1
            navigation?.boardedLeg = index + 1
            announceLegStart(force: false)
        }
    }

    private func updateWaiting(_ state: inout NavState, leg: TripLeg, index: Int, fix: (point: GeoPoint, accuracy: Double, speed: Double)?) {
        state.legETA = leg.departure
        if let fix, let origin = leg.origin.coordinate {
            state.legRemaining = fix.point.distance(to: origin)
        }
        guard let departure = leg.departure else { return }
        if let fix {
            if detectBoarding(leg: leg, index: index, fix: fix) {
                navigation?.boardedLeg = index
                announceBoarded(leg)
                return
            }
            // Verpasst: Abfahrt ist 2 Minuten vorbei und man steht noch an der Haltestelle.
            if !leg.isCancelled, Date() > departure.addingTimeInterval(150), let origin = leg.origin.coordinate,
               fix.point.distance(to: origin) < 200, fix.speed < 3 {
                navMissedLeg = index
            }
        } else if Date() > departure.addingTimeInterval(60), !leg.isCancelled {
            // Ohne GPS nach Fahrplan einsteigen.
            navigation?.boardedLeg = index
        }
    }

    private func detectBoarding(leg: TripLeg, index: Int, fix: (point: GeoPoint, accuracy: Double, speed: Double)) -> Bool {
        guard let departure = leg.departure, Date() > departure.addingTimeInterval(-120),
              let geometry = legGeometry(index),
              let projection = geometry.path.project(fix.point) else { return false }
        let onLine = projection.offset < max(45, fix.accuracy * 1.5)
        return onLine && (projection.along > 160 || (fix.speed > 5 && projection.along > 60))
    }

    private func updateRiding(_ state: inout NavState, leg: TripLeg, index: Int, fix: (point: GeoPoint, accuracy: Double, speed: Double)?) {
        let geometry = legGeometry(index)
        let now = Date()
        var along: Double?
        if let fix, let geometry, let projection = geometry.path.project(fix.point), projection.offset < 400 {
            let previous = navLastAlong[index] ?? 0
            let value = max(projection.along, previous - 80)
            navLastAlong[index] = value
            along = value
        }

        if let along, let geometry {
            let length = geometry.path.length
            state.legProgress = length > 0 ? min(1, along / length) : 0
            state.legRemaining = max(0, length - along)
            state.position = geometry.path.point(at: along) ?? state.position
            if let next = geometry.stopAlong.indices.first(where: { geometry.stopAlong[$0] > along + 25 }) {
                state.nextStopIndex = next
                state.stopsRemaining = max(0, leg.stops.count - next)
            } else {
                state.nextStopIndex = leg.stops.indices.last
                state.stopsRemaining = 0
            }
            // Abweichung zum Fahrplan an der aktuellen Stelle → Ankunft hochrechnen.
            if let scheduled = scheduledTime(at: along, leg: leg, geometry: geometry) {
                let raw = min(30 * 60, max(-6 * 60, now.timeIntervalSince(scheduled)))
                let smoothed = navSmoothedDelta.map { $0 * 0.7 + raw * 0.3 } ?? raw
                navSmoothedDelta = smoothed
                state.scheduleDelta = smoothed
                if let arrival = leg.arrival {
                    let known = leg.destination.delayMinutes > 0 ? 0 : smoothed
                    state.legETA = max(now, arrival.addingTimeInterval(leg.isRealtime ? smoothed * 0.5 + known * 0.5 : smoothed))
                }
            }
            var atDestination = (state.legRemaining ?? .infinity) < 40
            if let fix, let target = leg.destination.coordinate, fix.point.distance(to: target) < 45 { atDestination = true }
            if atDestination {
                announceExit(leg: leg, index: index, now: true)
                advanceLeg()
                return
            }
        } else {
            // Nach Fahrplan (Live-Zeiten, wenn vorhanden).
            if let start = leg.departure, let end = leg.arrival, end > start {
                state.legProgress = min(1, max(0, now.timeIntervalSince(start) / end.timeIntervalSince(start)))
            }
            if let next = leg.stops.indices.first(where: { (leg.stops[$0].arrival ?? .distantPast) > now.addingTimeInterval(-20) }) {
                state.nextStopIndex = next
                state.stopsRemaining = max(0, leg.stops.count - next)
            }
            if let geometry {
                state.position = geometry.path.point(at: geometry.path.length * state.legProgress)
            }
            if let end = leg.arrival, now > end.addingTimeInterval(45) {
                advanceLeg()
                return
            }
        }

        // Ausstiegs-Hinweis.
        if settings.navigationExitAlert, let eta = state.legETA {
            let lead = Double(max(1, settings.exitAlertMinutes) * 60)
            let close = eta.timeIntervalSince(now) <= lead + 20 || (state.legRemaining ?? .infinity) < 450 || state.stopsRemaining == 1
            if close, let departure = leg.departure, now > departure.addingTimeInterval(45) {
                announceExit(leg: leg, index: index, now: false)
            }
            if settings.navigationExitAlarm { scheduleExitAlarm(leg: leg, index: index, eta: eta, lead: lead) }
        }
    }

    /// Fahrplanzeit an einer Stelle der Strecke (zwischen zwei Halten interpoliert).
    private func scheduledTime(at along: Double, leg: TripLeg, geometry: LegGeometry) -> Date? {
        let stops = leg.stops
        guard stops.count >= 2, geometry.stopAlong.count == stops.count else { return nil }
        for i in 0..<(stops.count - 1) {
            let a = geometry.stopAlong[i], b = geometry.stopAlong[i + 1]
            guard along >= a, along <= b || i == stops.count - 2 else { continue }
            guard let ta = stops[i].plannedDeparture ?? stops[i].plannedArrival,
                  let tb = stops[i + 1].plannedArrival ?? stops[i + 1].plannedDeparture else { return nil }
            let fraction = b > a ? min(1, max(0, (along - a) / (b - a))) : 0
            return ta.addingTimeInterval(tb.timeIntervalSince(ta) * fraction)
        }
        return nil
    }

    private func advanceLeg() {
        guard let session = navigation else { return }
        cancelExitAlarm()
        let next = session.legIndex + 1
        navigation?.legIndex = next
        walkGuide = nil
        navOffRouteCount = 0
        navSmoothedDelta = nil
        if next >= session.journey.legs.count {
            arrived()
        } else {
            announceLegStart(force: false)
        }
        saveNavigation()
    }

    private func arrived() {
        haptic(.success)
        guard !navAnnounced.contains("arrived") else { return }
        navAnnounced.insert("arrived")
        let name = navigation?.destination.name ?? navigation?.journey.destinationName ?? "Ziel"
        speakTransit("Du hast dein Ziel erreicht: \(name).")
        Task {
            await NotificationService.post(id: "nav-arrived", title: "Angekommen", body: name)
            updateNavigationActivity(force: true)
            try? await Task.sleep(for: .seconds(90))
            if navigation?.legIndex ?? 0 >= navigation?.journey.legs.count ?? 0 { await endNavigation() }
        }
    }
}

// MARK: - Fußweg

extension AppModel {
    func currentWalkGuide(for index: Int, leg: TripLeg) -> WalkGuide? {
        if let walkGuide, walkGuide.legIndex == index { return walkGuide }
        var path = leg.drawPath
        // Startet die Route am eigenen Standort, beginnt der Weg dort.
        if index == 0, path.count < 2, let point = location.point, let target = leg.destination.coordinate {
            path = [point, target]
        }
        guard path.count >= 2 else { return nil }
        let guide = WalkGuide(legIndex: index, path: path, instructions: leg.instructions, isApple: false)
        walkGuide = guide
        return guide
    }

    /// Neue Fußroute über Apple Karten, wenn man vom Weg abweicht.
    func reroute(index: Int, from: GeoPoint, to target: GeoPoint) async {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.clCoordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: target.clCoordinate))
        request.transportType = .walking
        guard let route = try? await MKDirections(request: request).calculate().routes.first,
              navigation?.legIndex == index else { return }
        let points = route.polyline.geoPoints
        guard points.count >= 2 else { return }
        var instructions: [WalkInstruction] = []
        for step in route.steps where !step.instructions.isEmpty {
            let stepPoints = step.polyline.geoPoints
            instructions.append(WalkInstruction(
                text: step.instructions,
                street: nil,
                turn: Self.turn(from: step.instructions),
                distance: step.distance,
                coordinate: stepPoints.first
            ))
        }
        walkGuide = WalkGuide(legIndex: index, path: points, instructions: instructions, isApple: true)
        navLastAlong[index] = 0
        navOffRouteCount = 0
        if let first = instructions.first {
            speakWalking("Route wird neu berechnet. \(first.text)")
        }
        updateNavigation(with: location.current)
    }

    private static func turn(from text: String) -> String {
        let value = text.lowercased()
        if value.contains("scharf links") { return "SHARP_LEFT" }
        if value.contains("scharf rechts") { return "SHARP_RIGHT" }
        if value.contains("leicht links") || value.contains("links halten") { return "SLIGHT_LEFT" }
        if value.contains("leicht rechts") || value.contains("rechts halten") { return "SLIGHT_RIGHT" }
        if value.contains("links") || value.contains("left") { return "LEFT" }
        if value.contains("rechts") || value.contains("right") { return "RIGHT" }
        if value.contains("ziel") || value.contains("destination") || value.contains("erreicht") { return "DESTINATION" }
        return "STRAIGHT"
    }
}

extension MKPolyline {
    var geoPoints: [GeoPoint] {
        var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&coordinates, range: NSRange(location: 0, length: pointCount))
        return coordinates.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Ansagen

extension AppModel {
    var canSpeakWalking: Bool {
        settings.voiceWalking && (!settings.voiceOnlyWithHeadphones || SpeechService.headphonesConnected)
    }

    var canSpeakTransit: Bool {
        (settings.headphoneAnnouncements && SpeechService.headphonesConnected) || canSpeakWalking
    }

    func speakWalking(_ text: String) {
        guard canSpeakWalking else { return }
        speech.speak(text)
    }

    func speakTransit(_ text: String, urgent: Bool = false) {
        guard canSpeakTransit else { return }
        speech.speak(text, urgent: urgent)
    }

    private func announceWalkInstruction(_ instruction: WalkInstruction, index: Int, leg: Int, distance: Double) {
        guard canSpeakWalking else { return }
        let base = "walk-\(leg)-\(index)"
        if distance < 30, !navAnnounced.contains(base + "-now") {
            navAnnounced.insert(base + "-now")
            navAnnounced.insert(base + "-pre")
            speech.speak(instruction.text)
        } else if distance < 160, distance > 90, !navAnnounced.contains(base + "-pre") {
            navAnnounced.insert(base + "-pre")
            speech.speak("In \(DistanceText.spoken(distance)): \(instruction.text)")
        }
    }

    /// Ansage zu Beginn eines Abschnitts.
    func announceLegStart(force: Bool) {
        guard let session = navigation, let leg = session.journey.legs[safe: session.legIndex] else { return }
        let key = "start-\(session.legIndex)"
        guard force || !navAnnounced.contains(key) else { return }
        navAnnounced.insert(key)
        haptic(.success)
        if leg.isWalk {
            let target = leg.destination.name
            let next = session.journey.legs[safe: session.legIndex + 1]
            var text = "Zu Fuß \(leg.walkMinutes) Minuten zu \(target)."
            if let next, !next.isWalk, let platform = next.origin.platform {
                text += " Dort \(next.mode.platformWord) \(platform)."
            }
            if let first = leg.instructions.first(where: { $0.turn != "DESTINATION" }), first.text != "Geradeaus weiter" {
                text += " \(first.text)."
            }
            speakWalking(text)
        } else {
            var text = "\(leg.mode.title) \(leg.badgeLine) Richtung \(leg.direction ?? leg.destination.name)"
            if let platform = leg.origin.platform { text += ", \(leg.mode.platformWord) \(platform)" }
            if let departure = leg.departure { text += ", Abfahrt \(Formatting.clock(departure))" }
            speakTransit(text + ".")
        }
        updateNavigationActivity(force: true)
    }

    private func announceBoarded(_ leg: TripLeg) {
        haptic(.success)
        let stops = leg.stops.count > 1 ? " \(leg.stops.count - 1) Halte bis \(leg.destination.name)." : ""
        speakTransit("Eingestiegen in \(leg.badgeLine).\(stops)")
        updateNavigationActivity(force: true)
    }

    private func announceExit(leg: TripLeg, index: Int, now: Bool) {
        let key = "exit-\(index)"
        guard !navAnnounced.contains(key) else { return }
        navAnnounced.insert(key)
        haptic(.warning)
        let next = navigation?.journey.legs[safe: index + 1]
        var followUp = ""
        if let next {
            if next.isWalk, let after = navigation?.journey.legs[safe: index + 2], !after.isWalk {
                followUp = " Danach \(after.badgeLine)" + (after.origin.platform.map { " von \(after.mode.platformWord) \($0)" } ?? "") + "."
            } else if !next.isWalk {
                followUp = " Umsteigen in \(next.badgeLine)" + (next.origin.platform.map { ", \(next.mode.platformWord) \($0)" } ?? "") + "."
            } else {
                followUp = " Danach zu Fuß weiter."
            }
        }
        let title = now ? "Jetzt aussteigen" : "Gleich aussteigen"
        speakTransit("\(title): \(leg.destination.name).\(followUp)", urgent: true)
        Task { await NotificationService.post(id: "nav-exit-\(index)", title: "\(title) · \(leg.destination.name)", body: "\(leg.badgeLine).\(followUp)") }
        updateNavigationActivity(force: true)
    }

    private func scheduleExitAlarm(leg: TripLeg, index: Int, eta: Date, lead: TimeInterval) {
        let fire = eta.addingTimeInterval(-lead)
        guard fire > Date().addingTimeInterval(20) else { return }
        if let current = navExitAlarm, current.leg == index, abs(current.fire.timeIntervalSince(fire)) < 60 { return }
        cancelExitAlarm()
        navExitAlarm = (index, fire, nil)
        Task {
            let id = try? await AlarmService.schedule(
                title: "Aussteigen",
                alertTitle: "Gleich aussteigen: \(leg.destination.name)",
                subtitle: leg.badgeLine,
                line: leg.badgeLine,
                mode: leg.mode,
                eventDate: eta,
                fireDate: fire
            )
            if navExitAlarm?.leg == index, navExitAlarm?.fire == fire { navExitAlarm?.id = id } else { AlarmService.cancel(id) }
        }
    }

    func cancelExitAlarm() {
        AlarmService.cancel(navExitAlarm?.id)
        navExitAlarm = nil
    }
}

// MARK: - Live-Daten & Störungen

extension AppModel {
    private struct LegUpdate: Sendable {
        var departure: Departure?
        var route: [JourneyStop]?
    }

    /// Holt für alle kommenden Abschnitte Echtzeit, Gleise und Ausfälle.
    func refreshNavigation(force: Bool) async {
        guard let session = navigation, !navRefreshing else { return }
        if !force, Date().timeIntervalSince(navLastRefresh) < 20 { return }
        navRefreshing = true
        navLastRefresh = .now
        defer { navRefreshing = false }

        let legs = session.journey.legs
        var targets: [(Int, TripLeg, Bool)] = []
        for (index, leg) in legs.enumerated() where index >= session.legIndex && !leg.isWalk {
            let boarded = session.boardedLeg == index
            guard let departure = leg.departure else { continue }
            // Ferne Abschnitte einer langen Reise werden später live geprüft.
            if !boarded, departure.timeIntervalSinceNow > 3 * 3_600 { continue }
            targets.append((index, leg, boarded))
            if targets.count >= 4 { break }
        }
        guard !targets.isEmpty else { return }

        let client = self.client
        let updates = await withTaskGroup(of: (Int, LegUpdate).self) { group -> [Int: LegUpdate] in
            for (index, leg, boarded) in targets {
                group.addTask { (index, await Self.liveUpdate(for: leg, boarded: boarded, client: client)) }
            }
            var result: [Int: LegUpdate] = [:]
            for await (index, update) in group { result[index] = update }
            return result
        }

        guard var current = navigation, current.journey.id == session.journey.id else { return }
        var journey = current.journey
        for (index, update) in updates where journey.legs.indices.contains(index) {
            apply(update, to: &journey.legs[index])
        }
        propagateWalkTimes(&journey)
        current.journey = journey
        navigation = current
        navLegGeometry = navLegGeometry.filter { updates[$0.key]?.route == nil }
        saveNavigation()
        updateNavigation(with: location.current)
        await evaluateProblems()
        announceArrivalShift()
        updateNavigationActivity(force: true)
    }

    private nonisolated static func liveUpdate(for leg: TripLeg, boarded: Bool, client: VRRClient) async -> LegUpdate {
        var update = LegUpdate()
        if !boarded, let stopID = leg.origin.stopID ?? leg.origin.numericStopID, let planned = leg.origin.planned {
            let stop = Stop(id: stopID, name: leg.origin.name, coordinate: leg.origin.coordinate)
            let at: Date? = planned.timeIntervalSinceNow > 40 * 60 ? planned.addingTimeInterval(-10 * 60) : nil
            if let departures = try? await client.departures(for: stop, limit: 80, at: at) {
                update.departure = departures.first { Self.matches($0, leg: leg) }
            }
        }
        if let departure = leg.asDeparture, departure.tripCode != nil,
           let route = try? await client.route(for: departure), !route.isEmpty {
            update.route = route
        }
        return update
    }

    private nonisolated static func matches(_ departure: Departure, leg: TripLeg) -> Bool {
        guard let planned = leg.origin.planned else { return false }
        let sameTime = abs(departure.plannedTime.timeIntervalSince(planned)) < 90
        if let tripCode = leg.tripCode, let other = departure.tripCode {
            return tripCode == other && sameTime
        }
        return sameTime && Departure.canonical(departure.line) == Departure.canonical(leg.badgeLine)
    }

    private func apply(_ update: LegUpdate, to leg: inout TripLeg) {
        if let departure = update.departure {
            if let estimated = departure.estimatedTime { leg.origin.estimated = estimated }
            leg.isCancelled = departure.isCancelled
            leg.isRealtime = leg.isRealtime || departure.isRealtime
            if let platform = departure.platform?.label {
                if leg.origin.plannedPlatform == nil, let old = leg.origin.platform, old != platform { leg.origin.plannedPlatform = old }
                leg.origin.platform = platform
            }
            var seen = Set(leg.messages.map(\.id))
            leg.messages += departure.messages.filter { seen.insert($0.id).inserted }
        }
        if let route = update.route {
            func same(_ stop: JourneyStop, _ point: TripPoint) -> Bool {
                if let id = point.stopID, AppModel.globalStopID(stop.stopID) == AppModel.globalStopID(id) { return true }
                return stop.name == point.name
            }
            let originIndex = route.firstIndex { same($0, leg.origin) }
            let destinationIndex = route.lastIndex { same($0, leg.destination) }
            if let originIndex, update.departure == nil {
                if let estimated = route[originIndex].estimatedDeparture { leg.origin.estimated = estimated }
                if route[originIndex].isCancelled { leg.isCancelled = true }
            }
            if let destinationIndex {
                if let estimated = route[destinationIndex].estimatedArrival { leg.destination.estimated = estimated }
                if let originIndex, originIndex < destinationIndex {
                    let slice = Array(route[originIndex...destinationIndex])
                    if leg.stops.isEmpty || slice.count == leg.stops.count {
                        leg.stops = slice
                    } else {
                        // Nur Zeiten übernehmen.
                        for i in leg.stops.indices {
                            if let match = slice.first(where: { AppModel.globalStopID($0.stopID) == AppModel.globalStopID(leg.stops[i].stopID) }) {
                                leg.stops[i].estimatedArrival = match.estimatedArrival ?? leg.stops[i].estimatedArrival
                                leg.stops[i].estimatedDeparture = match.estimatedDeparture ?? leg.stops[i].estimatedDeparture
                                leg.stops[i].isCancelled = match.isCancelled
                            }
                        }
                    }
                }
            } else if update.departure != nil, let delay = leg.origin.estimated.flatMap({ est in leg.origin.planned.map { est.timeIntervalSince($0) } }),
                      let planned = leg.destination.planned {
                // Ohne Fahrtverlauf: Verspätung der Abfahrt übertragen.
                leg.destination.estimated = planned.addingTimeInterval(delay)
            }
        } else if let departure = update.departure, let planned = leg.destination.planned {
            leg.destination.estimated = planned.addingTimeInterval(departure.time.timeIntervalSince(departure.plannedTime))
        }
    }

    /// Fußwege zwischen Fahrzeugen bekommen die Live-Zeiten der Nachbarn.
    private func propagateWalkTimes(_ journey: inout Journey) {
        for index in journey.legs.indices where journey.legs[index].isWalk {
            if index > 0, let arrival = journey.legs[index - 1].destination.estimated {
                journey.legs[index].origin.estimated = arrival
                journey.legs[index].destination.estimated = arrival.addingTimeInterval(journey.legs[index].duration)
            }
        }
    }

    /// Prüft Ausfälle und geplatzte Anschlüsse. Neue schwere Probleme lösen Wecker + Alternativen aus.
    func evaluateProblems() async {
        guard let session = navigation else { return }
        let journey = session.journey
        var problems: [NavProblem] = []
        for (index, leg) in journey.legs.enumerated() where index >= session.legIndex && !leg.isWalk && session.boardedLeg != index {
            if leg.isCancelled {
                problems.append(NavProblem(
                    id: "cancel-\(index)-\(leg.lineID ?? leg.badgeLine)",
                    kind: .cancelled,
                    title: "\(leg.badgeLine) fällt aus",
                    detail: "Die Fahrt um \(leg.origin.planned.map(Formatting.clock) ?? "–") ab \(leg.origin.name) findet nicht statt.",
                    legIndex: index
                ))
            } else if leg.origin.hasPlatformChange, let platform = leg.origin.platform {
                problems.append(NavProblem(
                    id: "platform-\(index)-\(platform)",
                    kind: .platformChange,
                    title: "\(leg.mode.platformWord)wechsel: \(leg.badgeLine) jetzt \(platform)",
                    detail: "Geplant war \(leg.mode.platformWord) \(leg.origin.plannedPlatform ?? "–").",
                    legIndex: index
                ))
            }
        }
        for transfer in journey.transfers where transfer.toLeg > session.legIndex || (transfer.toLeg == session.legIndex && session.boardedLeg != transfer.toLeg) {
            guard transfer.isBroken, !journey.legs[transfer.toLeg].isCancelled else { continue }
            let from = journey.legs[transfer.fromLeg], to = journey.legs[transfer.toLeg]
            problems.append(NavProblem(
                id: "transfer-\(transfer.toLeg)-\(to.lineID ?? to.badgeLine)",
                kind: .brokenTransfer,
                title: "Anschluss an \(to.badgeLine) wird verpasst",
                detail: "\(from.badgeLine) kommt \(from.arrival.map(Formatting.clock) ?? "–") in \(transfer.stopName) an, \(to.badgeLine) fährt \(to.departure.map(Formatting.clock) ?? "–").",
                legIndex: transfer.toLeg
            ))
        }
        if let missed = navMissedLeg, missed == session.legIndex, let leg = journey.legs[safe: missed] {
            problems.append(NavProblem(
                id: "missed-\(missed)",
                kind: .missed,
                title: "\(leg.badgeLine) verpasst?",
                detail: "Du bist noch an \(leg.origin.name). Hier sind die schnellsten Alternativen.",
                legIndex: missed
            ))
        }
        if let late = navLateProblem { problems.append(late) }
        if problems != navProblems { withAnimation(.snappy) { navProblems = problems } }

        let fresh = problems.filter { $0.isSevere && !navAlerted.contains($0.id) }
        guard !fresh.isEmpty else { return }
        fresh.forEach { navAlerted.insert($0.id) }
        await alertDisruption(fresh[0])
        await searchAlternatives(automatic: true)
    }

    /// Lokale Probleme (ohne Netz): verpasst, zu spät für den nächsten Bus.
    private func evaluateLocalProblems(state: NavState, journey: Journey) {
        var late: NavProblem?
        if state.phase == .walking, state.isGPS, let eta = state.legETA,
           let next = journey.legs[safe: state.legIndex + 1], !next.isWalk, let departure = next.departure,
           eta > departure.addingTimeInterval(45) {
            late = NavProblem(
                id: "late-\(state.legIndex + 1)",
                kind: .late,
                title: "Knapp: \(next.badgeLine) fährt \(Formatting.clock(departure))",
                detail: "Zu Fuß bist du voraussichtlich \(Formatting.clock(eta)) an \(next.origin.name). Beeil dich oder sieh dir Alternativen an.",
                legIndex: state.legIndex + 1
            )
        }
        if late?.id != navLateProblem?.id {
            navLateProblem = late
            if let late, !navAlerted.contains(late.id) {
                navAlerted.insert(late.id)
                speakTransit(late.title)
            }
            Task { await evaluateProblems() }
        } else if navMissedLeg != nil, !navProblems.contains(where: { $0.kind == .missed }) {
            Task { await evaluateProblems() }
        }
    }

    private func alertDisruption(_ problem: NavProblem) async {
        haptic(.error)
        let leg = navigation?.journey.legs[safe: problem.legIndex]
        speakTransit("Achtung. \(problem.title). Ich suche die schnellste Alternative.", urgent: true)
        if settings.disruptionAlarm {
            _ = try? await AlarmService.schedule(
                title: "Verbindung gestört",
                alertTitle: problem.title,
                subtitle: "Öffne Abfahrt für die schnellste Alternative",
                line: leg?.badgeLine ?? "!",
                mode: leg?.mode ?? .other,
                eventDate: .now,
                fireDate: .now
            )
        }
        await NotificationService.post(id: "nav-problem-\(problem.id)", title: problem.title, body: problem.detail + " Tippe für Alternativen.")
        updateNavigationActivity(force: true)
    }

    /// Größere Änderungen der Ankunftszeit melden (lange Reisen werden laufend korrigiert).
    private func announceArrivalShift() {
        guard let arrival = navState?.arrivalETA ?? navigation?.journey.arrival else { return }
        guard let last = navLastAnnouncedArrival else { navLastAnnouncedArrival = arrival; return }
        let shift = arrival.timeIntervalSince(last) / 60
        guard abs(shift) >= 5 else { return }
        navLastAnnouncedArrival = arrival
        let text = "Neue Ankunftszeit \(Formatting.clock(arrival)) (\(shift > 0 ? "+" : "")\(Int(shift.rounded())) Min)"
        showToast(text, symbol: "clock.arrow.circlepath")
        speakTransit(text)
        if !isActive { Task { await NotificationService.post(id: "nav-arrival-shift", title: "Ankunft aktualisiert", body: text) } }
    }

    /// Sucht die schnellsten Alternativen ab dem aktuellen Standort oder dem nächsten Ausstieg.
    func searchAlternatives(automatic: Bool) async {
        guard let session = navigation, !navAlternativesLoading else { return }
        navAlternativesLoading = true
        defer { navAlternativesLoading = false }
        let journey = session.journey
        let index = session.legIndex
        var origin: Place
        var when = Date()
        var prefix: [TripLeg] = []
        if let leg = journey.legs[safe: index], !leg.isWalk, session.boardedLeg == index {
            // Im Fahrzeug: ab dem Ausstieg weiter.
            if let id = leg.destination.stopID {
                origin = Place(id: id, kind: .stop, name: leg.destination.name, coordinate: leg.destination.coordinate)
            } else if let coordinate = leg.destination.coordinate {
                origin = .coordinate(coordinate, name: leg.destination.name)
            } else {
                origin = .currentLocation
            }
            when = navState?.legETA ?? leg.arrival ?? .now
            prefix = Array(journey.legs[...index])
        } else if location.freshPoint(maxAge: 180) != nil {
            origin = .currentLocation
        } else if let leg = journey.legs[safe: index], let id = leg.origin.stopID {
            origin = Place(id: id, kind: .stop, name: leg.origin.name, coordinate: leg.origin.coordinate)
        } else {
            origin = session.origin
        }
        do {
            let results = try await client.trips(
                from: origin,
                to: session.destination,
                currentLocation: location.freshPoint(maxAge: 300) ?? location.point,
                at: when,
                options: session.options,
                count: 6
            )
            let usable = results.filter { !$0.hasBrokenConnection && ($0.departure ?? .distantPast) > when.addingTimeInterval(-60) }
            let merged = usable.map { alternative -> Journey in
                guard !prefix.isEmpty else { return alternative }
                var legs = prefix + alternative.legs
                for i in legs.indices { legs[i].id = "\(i)" }
                return Journey(id: Journey.signature(legs), legs: legs, interchanges: legs.filter { !$0.isWalk }.count - 1)
            }
            navAlternatives = merged.sorted { ($0.arrival ?? .distantFuture) < ($1.arrival ?? .distantFuture) }
            if automatic, isActive, !navAlternatives.isEmpty { showAlternatives = true }
            if automatic, let best = navAlternatives.first, let arrival = best.arrival {
                speakTransit("Schnellste Alternative: Ankunft \(Formatting.clock(arrival)).")
            }
        } catch {
            if !automatic { showToast(error.localizedDescription, symbol: "exclamationmark.triangle.fill") }
        }
    }

    /// Übernimmt eine Alternative als neue Route.
    func acceptAlternative(_ journey: Journey) async {
        guard var session = navigation else { return }
        let riding = session.boardedLeg == session.legIndex && !(session.journey.legs[safe: session.legIndex]?.isWalk ?? true)
        session.journey = journey
        if riding {
            // Präfix behält den aktuellen Abschnitt.
            session.boardedLeg = session.legIndex
        } else {
            session.legIndex = 0
            session.boardedLeg = nil
        }
        cancelExitAlarm()
        navigation = session
        navProblems = []
        navMissedLeg = nil
        navLateProblem = nil
        navAlternatives = []
        navLegGeometry = [:]
        navLastAlong = [:]
        walkGuide = nil
        navAnnounced = navAnnounced.filter { $0 == "arrived" }
        navLastAnnouncedArrival = journey.arrival
        showAlternatives = false
        saveNavigation()
        updateNavigation(with: location.current)
        showToast("Neue Route übernommen", symbol: "arrow.triangle.turn.up.right.diamond.fill")
        haptic(.success)
        if let arrival = journey.arrival { speakTransit("Neue Route. Ankunft \(Formatting.clock(arrival)).") }
        announceLegStart(force: true)
        await refreshNavigation(force: true)
    }
}

// MARK: - Live-Aktivität

extension AppModel {
    func updateNavigationActivity(force: Bool) {
        guard let session = navigation else { return }
        let now = Date()
        let state = navState
        let signature = "\(state?.legIndex ?? -1)-\(String(describing: state?.phase))-\(state?.nextInstruction ?? -1)-\(navProblems.count)"
        guard force || signature != navActivitySignature || now.timeIntervalSince(navLastActivityUpdate) > 15 else { return }
        navActivitySignature = signature
        navLastActivityUpdate = now
        let problems = navProblems
        let guide = walkGuide
        Task { await NavigationActivityService.update(session: session, state: state, problems: problems, guide: guide) }
    }
}
