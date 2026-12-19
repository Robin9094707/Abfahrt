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
    /// Position stammt von GPS (frisch oder im Stillstand bestätigt).
    var isGPS: Bool
    /// Standort ist erlaubt und eingeschaltet (sonst läuft alles nach Fahrplan).
    var hasLocation: Bool = false
    /// Spätestens hier losgehen, um das nächste Fahrzeug zu bekommen.
    var leaveAt: Date?
    /// Abfahrt ist vorbei, aber kein Einstieg erkannt.
    var departurePassed: Bool = false
    /// Im Fahrzeug eingecheckt, aber GPS liegt deutlich neben der Strecke.
    var awayFromVehicle: Bool = false
    /// Übernächste Anweisung, wenn sie direkt folgt („Dann rechts …“).
    var followingInstruction: Int?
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
            if !isApple, let index = instruction.pathIndex, routePath.cumulative.indices.contains(index) {
                // VRR: exakter Punkt im Wegverlauf.
                cursor = max(cursor, routePath.cumulative[index])
            } else if let coordinate = instruction.coordinate,
                      let projection = routePath.project(coordinate, within: cursor...max(cursor, routePath.length)),
                      projection.offset < 40 {
                cursor = max(cursor, projection.along)
            }
            along.append(cursor)
            if instruction.pathIndex == nil, instruction.coordinate == nil { cursor += instruction.distance }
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
        planDestination = place
        rememberPlace(place)
        selectedTab = .route
        let expected = planGeneration + 1
        await planTrips()
        guard !Task.isCancelled, expected == planGeneration, planDestination == place else { return }
        if let best = Journey.recommended(in: planResults, options: tripOptions, now: Date()) {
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
        navAlternativeSource = nil
        navAlternatives = []
        navAlerted = []
        navAnnounced = []
        navLegGeometry = [:]
        walkGuide = nil
        navWalkRouteLoading = nil
        navAwaySince = nil
        navMissedLeg = nil
        navLateProblem = nil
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
        navAlternativeSource = nil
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

/// Ein GPS-Punkt für die Navigation.
struct NavFix {
    var point: GeoPoint
    var accuracy: Double
    var speed: Double
    var age: TimeInterval
}

extension AppModel {
    private var walkSpeed: Double {
        switch navigation?.options.walkSpeed ?? .normal {
        case .slow: 1.05
        case .normal: 1.3
        case .fast: 1.55
        }
    }

    /// Kann die Navigation überhaupt mit GPS arbeiten?
    var navHasLocation: Bool {
        settings.gpsTracking && location.isAuthorized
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

    /// GPS-Punkt, wenn brauchbar. Im Stillstand kommen kaum neue Punkte – der letzte gilt dann weiter.
    private func navFix(from location: CLLocation?) -> NavFix? {
        guard navHasLocation, let location, location.horizontalAccuracy >= 0, location.horizontalAccuracy < 100 else { return nil }
        let age = Date().timeIntervalSince(location.timestamp)
        guard age < 600 else { return nil }
        return NavFix(
            point: GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            accuracy: location.horizontalAccuracy,
            speed: age < 15 ? max(0, location.speed) : 0,
            age: age
        )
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
        let fix = navFix(from: location)

        var state = NavState(
            legIndex: index, phase: .walking, position: fix?.point, isGPS: fix != nil,
            legProgress: 0, progress: 0, legRemaining: nil, nextInstruction: nil, instructionDistance: nil,
            legETA: leg.arrival, arrivalETA: journey.arrival, nextStopIndex: nil, stopsRemaining: nil,
            scheduleDelta: nil, offRoute: false, updatedAt: now
        )
        state.hasLocation = navHasLocation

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

        // Ankunftszeit: Abweichung des aktuellen Abschnitts auf den Rest übertragen, wenn kein Umstieg mehr folgt.
        if let legETA = state.legETA, let plannedEnd = leg.arrival, state.phase != .waiting {
            let shift = legETA.timeIntervalSince(plannedEnd)
            let followingTransit = journey.legs[(index + 1)...].contains { !$0.isWalk }
            if !followingTransit, let arrival = journey.arrival {
                state.arrivalETA = max(now, arrival.addingTimeInterval(shift))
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

    // MARK: Zu Fuß

    private func updateWalking(_ state: inout NavState, leg: TripLeg, index: Int, fix: NavFix?, journey: Journey) {
        let next = journey.legs[safe: index + 1]
        let guide = currentWalkGuide(for: index, leg: leg, from: fix?.point)

        // Ohne Standort: nur Fahrplan, Anweisungen als Liste.
        guard let fix, let guide, guide.routePath.length > 0 else {
            if let start = leg.departure, let end = leg.arrival, end > start {
                state.legProgress = min(1, max(0, Date().timeIntervalSince(start) / end.timeIntervalSince(start)))
            }
            state.nextInstruction = guide?.instructions.isEmpty == false ? 0 : nil
            if let next, !next.isWalk, let departure = next.departure {
                state.leaveAt = departure.addingTimeInterval(-leg.liveDuration - 60)
            }
            if !navHasLocation, let end = leg.arrival, Date() > end.addingTimeInterval(90), index + 1 < journey.legs.count {
                advanceLeg()
            }
            return
        }

        let length = guide.routePath.length
        let projection = guide.routePath.project(fix.point)
        let previous = navLastAlong[index] ?? 0
        // Nur kleine Rücksprünge zulassen (GPS-Rauschen), sonst die neue Position nehmen.
        var along = projection?.along ?? previous
        if along < previous, previous - along < 25 { along = previous }
        navLastAlong[index] = along
        let remaining = max(0, length - along)
        let target = leg.destination.coordinate ?? guide.path.last
        let direct = target.map { fix.point.distance(to: $0) } ?? remaining
        state.legRemaining = min(remaining + (projection?.offset ?? 0), max(remaining, direct))
        state.legProgress = length > 0 ? min(1, along / length) : 1
        state.legETA = Date().addingTimeInterval((state.legRemaining ?? remaining) / walkSpeed)

        // Wann losgehen? (Nächstes Fahrzeug minus Fußweg minus 1 Min Puffer.)
        if let next, !next.isWalk, let departure = next.departure {
            state.leaveAt = departure.addingTimeInterval(-((state.legRemaining ?? remaining) / walkSpeed) - 60)
        }

        // Vom Weg abgekommen → neu berechnen.
        let offset = projection?.offset ?? .infinity
        let offLimit = max(30, min(60, fix.accuracy * 1.5))
        if offset > offLimit, fix.age < 30 {
            navOffRouteCount += 1
            state.offRoute = navOffRouteCount >= 3
            if navOffRouteCount >= 3, Date().timeIntervalSince(navLastReroute) > 20, let target {
                navLastReroute = .now
                let from = fix.point
                Task { await loadWalkRoute(index: index, from: from, to: target, reason: .offRoute) }
            }
        } else {
            navOffRouteCount = 0
        }

        // Nächste Anweisung + Vorschau auf die übernächste.
        if let nextIndex = guide.instructionAlong.indices.first(where: { guide.instructionAlong[$0] > along + 5 }) {
            let distance = guide.instructionAlong[nextIndex] - along
            state.nextInstruction = nextIndex
            state.instructionDistance = distance
            if guide.instructionAlong.indices.contains(nextIndex + 1),
               guide.instructionAlong[nextIndex + 1] - guide.instructionAlong[nextIndex] < 60 {
                state.followingInstruction = nextIndex + 1
            }
            announceWalkInstruction(guide.instructions[nextIndex], index: nextIndex, leg: index, distance: distance, guide: guide.isApple)
        } else {
            state.nextInstruction = nil
            state.instructionDistance = state.legRemaining
        }

        // Ziel des Fußwegs erreicht?
        if remaining < 15 || direct < max(15, min(30, fix.accuracy)) {
            advanceLeg()
            return
        }

        // Schon im nächsten Fahrzeug? (Haltestelle wurde ohne GPS-Treffer erreicht.)
        if let next, !next.isWalk, fix.age < 30, detectBoarding(leg: next, index: index + 1, fix: fix) {
            navigation?.legIndex = index + 1
            navigation?.boardedLeg = index + 1
            announceBoarded(next)
        }
    }

    // MARK: An der Haltestelle

    private func updateWaiting(_ state: inout NavState, leg: TripLeg, index: Int, fix: NavFix?) {
        state.legETA = leg.departure
        if let fix, let origin = leg.origin.coordinate {
            state.legRemaining = fix.point.distance(to: origin)
        }
        guard let departure = leg.departure else { return }
        let now = Date()

        if navHasLocation {
            // Mit Standort: Einsteigen nur, wenn GPS die Fahrt wirklich zeigt.
            if let fix, fix.age < 30, detectBoarding(leg: leg, index: index, fix: fix) {
                navigation?.boardedLeg = index
                navMissedLeg = nil
                announceBoarded(leg)
                return
            }
            if now > departure.addingTimeInterval(90), !leg.isCancelled {
                state.departurePassed = true
                // Verpasst, wenn man 3 Minuten nach Abfahrt nicht auf der Strecke unterwegs ist.
                if now > departure.addingTimeInterval(180), let fix, !isOnLegPath(index: index, fix: fix, minAlong: 150) {
                    navMissedLeg = index
                }
            }
        } else if now > departure.addingTimeInterval(60), !leg.isCancelled {
            // Ohne Standort nach Fahrplan einsteigen.
            navigation?.boardedLeg = index
        }
    }

    private func detectBoarding(leg: TripLeg, index: Int, fix: NavFix) -> Bool {
        guard let departure = leg.departure, Date() > departure.addingTimeInterval(-120) else { return false }
        return isOnLegPath(index: index, fix: fix, minAlong: 160) || (fix.speed > 4.5 && isOnLegPath(index: index, fix: fix, minAlong: 60))
    }

    private func isOnLegPath(index: Int, fix: NavFix, minAlong: Double) -> Bool {
        guard let geometry = legGeometry(index), let projection = geometry.path.project(fix.point) else { return false }
        return projection.offset < max(45, min(90, fix.accuracy * 1.5)) && projection.along > minAlong
    }

    // MARK: Im Fahrzeug

    private func updateRiding(_ state: inout NavState, leg: TripLeg, index: Int, fix: NavFix?) {
        let geometry = legGeometry(index)
        let now = Date()
        var along: Double?
        if let fix, let geometry, let projection = geometry.path.project(fix.point) {
            if projection.offset < max(120, fix.accuracy * 2) {
                let previous = navLastAlong[index] ?? 0
                let value = previous - projection.along > 150 ? previous : max(projection.along, previous - 40)
                navLastAlong[index] = value
                along = value
                navAwaySince = nil
            } else if fix.age < 60 {
                // Deutlich neben der Strecke: wohl nicht (mehr) im Fahrzeug.
                if navAwaySince == nil { navAwaySince = now }
                if let since = navAwaySince, now.timeIntervalSince(since) > 60 { state.awayFromVehicle = true }
            }
        }

        if let along, let geometry {
            let length = geometry.path.length
            state.legProgress = length > 0 ? min(1, along / length) : 0
            state.legRemaining = max(0, length - along)
            if let next = geometry.stopAlong.indices.first(where: { geometry.stopAlong[$0] > along + 25 }) {
                state.nextStopIndex = next
                state.stopsRemaining = max(1, leg.stops.count - 1 - next + 1)
            } else {
                state.nextStopIndex = leg.stops.indices.last
                state.stopsRemaining = 1
            }
            // Abweichung zum Fahrplan an der aktuellen Stelle → Ankunft hochrechnen.
            if let scheduled = scheduledTime(at: along, leg: leg, geometry: geometry), let plannedArrival = leg.destination.planned {
                let raw = min(30 * 60, max(-6 * 60, now.timeIntervalSince(scheduled)))
                let smoothed = navSmoothedDelta.map { $0 * 0.75 + raw * 0.25 } ?? raw
                navSmoothedDelta = smoothed
                state.scheduleDelta = smoothed
                var eta = plannedArrival.addingTimeInterval(smoothed)
                // Live-Prognose des VRR mit einbeziehen.
                if let estimated = leg.destination.estimated { eta = Date(timeIntervalSince1970: (eta.timeIntervalSince1970 + estimated.timeIntervalSince1970) / 2) }
                state.legETA = max(now.addingTimeInterval((state.legRemaining ?? 0) / 25), eta)
            }
            var atDestination = (state.legRemaining ?? .infinity) < 40
            if let fix, let target = leg.destination.coordinate, fix.point.distance(to: target) < 40, fix.speed < 3 { atDestination = true }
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
            if let next = leg.stops.indices.dropFirst().first(where: { (leg.stops[$0].arrival ?? .distantPast) > now.addingTimeInterval(-20) }) {
                state.nextStopIndex = next
                state.stopsRemaining = max(1, leg.stops.count - next)
            }
            if let geometry, !state.isGPS || state.awayFromVehicle {
                state.position = geometry.path.point(at: geometry.path.length * state.legProgress)
            }
            if let end = leg.arrival, now > end.addingTimeInterval(navHasLocation ? 600 : 45) {
                advanceLeg()
                return
            }
        }

        // Ausstiegs-Hinweis (nur, wenn man wirklich unterwegs ist).
        if settings.navigationExitAlert, let eta = state.legETA, !state.awayFromVehicle {
            let lead = Double(max(1, settings.exitAlertMinutes) * 60)
            let close = eta.timeIntervalSince(now) <= lead + 20 || (state.legRemaining ?? .infinity) < 450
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

    /// Doch nicht eingestiegen: zurück zum Warten bzw. als verpasst markieren.
    func notBoarded() {
        guard let session = navigation else { return }
        navigation?.boardedLeg = nil
        navAwaySince = nil
        if let departure = session.journey.legs[safe: session.legIndex]?.departure, departure < Date() {
            navMissedLeg = session.legIndex
        }
        saveNavigation()
        updateNavigation(with: location.current)
        Task { await evaluateProblems() }
    }

    private func advanceLeg() {
        guard let session = navigation else { return }
        cancelExitAlarm()
        let next = session.legIndex + 1
        navigation?.legIndex = next
        walkGuide = nil
        navWalkRouteLoading = nil
        navOffRouteCount = 0
        navSmoothedDelta = nil
        navAwaySince = nil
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

// MARK: - Fußweg (Apple Karten)

extension AppModel {
    enum WalkRouteReason { case start, offRoute }

    /// Aktueller Fußweg. Bevorzugt eine Route von Apple Karten (genaue Straßennamen),
    /// bis sie da ist, dient der Weg des VRR als Vorlage.
    func currentWalkGuide(for index: Int, leg: TripLeg, from point: GeoPoint?) -> WalkGuide? {
        if let walkGuide, walkGuide.legIndex == index {
            return walkGuide
        }
        if navWalkRouteLoading != index, let target = leg.destination.coordinate {
            // Startpunkt: eigene Position, wenn man in der Nähe des Wegs ist oder es der erste Abschnitt ist.
            let start = point ?? leg.origin.coordinate ?? leg.drawPath.first
            if let start {
                navWalkRouteLoading = index
                Task { await loadWalkRoute(index: index, from: start, to: target, reason: .start) }
            }
        }
        var path = leg.drawPath
        if path.count < 2, let point, let target = leg.destination.coordinate { path = [point, target] }
        guard path.count >= 2 else { return nil }
        let guide = WalkGuide(legIndex: index, path: path, instructions: leg.instructions, isApple: false)
        walkGuide = guide
        return guide
    }

    /// Lädt die Fußroute über Apple Karten.
    func loadWalkRoute(index: Int, from: GeoPoint, to target: GeoPoint, reason: WalkRouteReason) async {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.clCoordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: target.clCoordinate))
        request.transportType = .walking
        guard let route = try? await MKDirections(request: request).calculate().routes.first,
              navigation?.legIndex == index else {
            // Fallback: Der VRR-Weg bleibt.
            return
        }
        var points = route.polyline.geoPoints
        // Letztes Stück bis exakt zum Steig ergänzen.
        if let last = points.last, last.distance(to: target) > 8 { points.append(target) }
        guard points.count >= 2 else { return }
        var instructions: [WalkInstruction] = []
        for (offset, step) in route.steps.enumerated() {
            let text = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let stepPoints = step.polyline.geoPoints
            let isLast = offset == route.steps.count - 1
            instructions.append(WalkInstruction(
                text: isLast ? Self.arrivalText(for: navigation?.journey.legs[safe: index + 1], leg: navigation?.journey.legs[safe: index]) : text,
                street: nil,
                turn: isLast ? "DESTINATION" : Self.turn(from: text),
                distance: step.distance,
                coordinate: isLast ? (stepPoints.last ?? target) : stepPoints.first
            ))
        }
        let previous = walkGuide
        walkGuide = WalkGuide(legIndex: index, path: points, instructions: instructions, isApple: true)
        navLastAlong[index] = 0
        navOffRouteCount = 0
        if reason == .offRoute, previous != nil, let first = instructions.first {
            speakWalking("Route wird neu berechnet. \(first.text)")
        }
        updateNavigation(with: location.current)
    }

    private static func arrivalText(for next: TripLeg?, leg: TripLeg?) -> String {
        if let next, !next.isWalk {
            if let platform = next.origin.platform { return "Zu \(next.mode.platformWord) \(platform) – Ziel erreicht" }
            return "Haltestelle \(next.origin.name) erreicht"
        }
        return "Ziel erreicht" + (leg.map { ": \($0.destination.name)" } ?? "")
    }

    private static func turn(from text: String) -> String {
        let value = text.lowercased()
        if value.contains("wenden") || value.contains("kehrt") { return "U_TURN" }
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

    private func announceWalkInstruction(_ instruction: WalkInstruction, index: Int, leg: Int, distance: Double, guide isApple: Bool) {
        guard canSpeakWalking else { return }
        let base = "walk-\(leg)-\(isApple ? "a" : "v")-\(index)"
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
                detail: "Seit der Abfahrt wurde keine Fahrt erkannt. Tippe auf Alternativen für die schnellste Verbindung ab deinem Standort.",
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
        // Wecker nur bei Störungen, die man selbst nicht sieht (Ausfall, Anschluss weg).
        if settings.disruptionAlarm, problem.kind == .cancelled || problem.kind == .brokenTransfer {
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

    func searchAlternatives(automatic: Bool) async {
        guard let session = navigation, !navAlternativesLoading else { return }
        navAlternativesLoading = true
        navAlternativeSource = nil
        navAlternatives = []
        defer { navAlternativesLoading = false }
        let index = session.legIndex
        guard let leg = session.journey.legs[safe: index] else { return }
        let point = location.freshPoint(maxAge: 180)
        let starts: [DiversionStart]
        if session.boardedLeg == index && !leg.isWalk {
            starts = DiversionStart.exits(session: session, next: navState?.nextStopIndex, eta: navState?.legETA, now: .now)
        } else {
            let origin: Place
            if point != nil { origin = .currentLocation }
            else if let id = leg.origin.stopID {
                origin = Place(id: id, kind: .stop, name: leg.origin.name, coordinate: leg.origin.coordinate)
            } else if let coordinate = leg.origin.coordinate {
                origin = .coordinate(coordinate, name: leg.origin.name)
            } else { origin = session.origin }
            starts = [DiversionStart(place: origin, time: Date().addingTimeInterval(-30), prefix: [])]
        }
        let client = self.client
        let batches = await withTaskGroup(of: [Journey]?.self, returning: [[Journey]].self) { group in
            for start in starts {
                group.addTask {
                    guard let results = try? await client.trips(from: start.place, to: session.destination,
                        currentLocation: point, at: start.time, options: session.options, count: 6) else { return nil }
                    return results.compactMap { start.merge($0, session: session) }
                }
            }
            var batches: [[Journey]] = []
            for await batch in group {
                if let batch { batches.append(batch) }
            }
            return batches
        }
        guard !Task.isCancelled, let current = navigation, current.startedAt == session.startedAt,
              current.legIndex == index, current.journey.id == session.journey.id,
              current.boardedLeg == session.boardedLeg else { return }
        if batches.isEmpty && !starts.isEmpty {
            showToast("VRR konnte keine Routen laden", symbol: "wifi.exclamationmark")
        }
        var seen = Set<String>()
        navAlternativeSource = session
        navAlternatives = batches.flatMap { $0 }
            .filter { $0.id != session.journey.id && alternativeIsCurrent($0) }
            .sorted { ($0.arrival ?? .distantFuture) < ($1.arrival ?? .distantFuture) }
            .filter { seen.insert($0.id).inserted }
        if automatic, let best = navAlternatives.first {
            if isActive { showAlternatives = true }
            speakTransit(alternativeAdvice(best))
        }
    }

    private func alternativeIsCurrent(_ journey: Journey) -> Bool {
        guard let source = navAlternativeSource, let current = navigation,
              current.startedAt == source.startedAt, current.legIndex == source.legIndex,
              current.journey.id == source.journey.id, current.boardedLeg == source.boardedLeg else { return false }
        let index = current.legIndex
        let riding = current.boardedLeg == index
        if riding {
            guard let ride = journey.legs[safe: index], let eta = ride.arrival, eta > Date(),
                  let active = current.journey.legs[safe: index] else { return false }
            if let next = navState?.nextStopIndex, !ride.stops.isEmpty, ride.stops.count <= next { return false }
            if let stop = active.stops.first(where: { $0.stopID == ride.destination.stopID }),
               stop.isCancelled || (stop.estimatedArrival ?? eta) > eta.addingTimeInterval(60) { return false }
        }
        let remaining = journey.legs.dropFirst(riding ? index + 1 : 0)
        if let next = remaining.first(where: { !$0.isWalk }), let time = next.departure {
            guard time > Date() else { return false }
        }
        return true
    }

    func alternativeAdvice(_ journey: Journey) -> String {
        guard let session = navigation else { return "" }
        var parts: [String] = []
        var start = 0
        if session.boardedLeg == session.legIndex, let ride = journey.legs[safe: session.legIndex] {
            parts.append("In \(ride.destination.name) aussteigen.")
            start = session.legIndex + 1
        }
        if let next = journey.legs.dropFirst(start).first(where: { !$0.isWalk }) {
            let time = next.departure.map { " um " + Formatting.clock($0) } ?? ""
            let platform = next.origin.platform.map { ", \(next.mode.platformWord) \($0)" } ?? ""
            parts.append("\(next.badgeLine)\(time) ab \(next.origin.name)\(platform).")
        } else { parts.append("Zu Fuß weiter zum Ziel.") }
        if let arrival = journey.arrival {
            parts.append("Ankunft \(Formatting.clock(arrival)).")
            if !session.journey.hasBrokenConnection, let original = navState?.arrivalETA ?? session.journey.arrival {
                let minutes = Int(original.timeIntervalSince(arrival) / 60)
                if minutes > 0 { parts.append("\(minutes) Min früher.") }
            }
        }
        return parts.joined(separator: " ")
    }

    /// Übernimmt eine Alternative als neue Route.
    func acceptAlternative(_ journey: Journey) async {
        guard alternativeIsCurrent(journey) else {
            showToast("Fahrt hat sich geändert. Suche erneut …", symbol: "arrow.clockwise")
            await searchAlternatives(automatic: false)
            return
        }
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
        navAlternativeSource = nil
        navAlternatives = []
        navLegGeometry = [:]
        navLastAlong = [:]
        walkGuide = nil
        navWalkRouteLoading = nil
        navAwaySince = nil
        navAlerted = []
        navSmoothedDelta = nil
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
