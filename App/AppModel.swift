import BackgroundTasks
import CoreLocation
import Foundation
import Observation
import SwiftUI
import UIKit
import WidgetKit

enum AppTab: Hashable {
    case here
    case map
    case route
    case mine
    case search
}

/// Live-Board einer Haltestelle. Eigenes Objekt pro Haltestelle, damit ein Update
/// nur die Ansichten dieser Haltestelle neu zeichnet.
@MainActor
@Observable
final class StopBoard {
    var departures: [Departure] = []
    var updatedAt: Date?
    var isLoading = false
    var error: String?

    /// Platzhalter für Haltestellen ohne geladenes Board. Wird nie verändert.
    static let empty = StopBoard()
}

/// Vermuteter Steig, an dem die Person gerade steht.
struct PlatformMatch: Equatable {
    var label: String
    var distance: Double
    var isConfident: Bool
}

enum HerePhase: Equatable {
    case needsPermission
    case denied
    case locating
    case searching
    case ready
    case noStops
    case failed(String)
}

@MainActor
@Observable
final class AppModel {
    // Persistent
    var settings: AppSettings { didSet { SharedStore.settings = settings } }
    var favoriteLines: [FavoriteLine]
    var favoriteStops: [Stop]
    private(set) var recentStops: [Stop]
    var checkIn: CheckIn?
    var alarms: [SmartAlarm]

    // Navigation
    var selectedTab: AppTab = .here
    var presentedStop: Stop?
    var presentedDeparture: Departure?
    var showTrip = false
    var showSettings = false
    var showCheckInPicker = false
    var showAlarmPlanner = false
    var showMessages = false
    var alarmDraft: AlarmDraft?
    /// Anzahl offener Sheets, die selbst Wecker-Editoren zeigen können.
    var nestedSheets = 0

    // Hier
    private(set) var herePhase: HerePhase = .locating
    private(set) var nearbyStops: [Stop] = []
    private(set) var hereStopID: String?
    private(set) var stopPinnedByUser = false
    @ObservationIgnored private var lastNearbyQuery: (point: GeoPoint, date: Date)?

    /// Boards je Haltestelle. Das Wörterbuch ändert sich nur beim ersten Laden einer Haltestelle.
    private(set) var boards: [String: StopBoard] = [:]

    // Fahrt (GPS)
    var tripLive: TripLive?
    var tripStreet: StreetRoute?
    @ObservationIgnored var tripSamples: [(date: Date, along: Double)] = []
    @ObservationIgnored var lastTripActivityUpdate = Date.distantPast
    @ObservationIgnored var offRouteCount = 0

    // Meldungen & Liniengeometrie
    var serviceMessages: [ServiceMessage] = []
    var messagesUpdatedAt: Date?
    var messagesLoading = false
    @ObservationIgnored var messagesByLine: [String: [ServiceMessage]] = [:]
    @ObservationIgnored var messagesByCanonicalLine: [String: [ServiceMessage]] = [:]
    @ObservationIgnored var messagesByStop: [String: [ServiceMessage]] = [:]
    @ObservationIgnored var geometryCache: [String: [[GeoPoint]]] = [:]

    // Wecker-Engine
    @ObservationIgnored var isEvaluatingAlarms = false
    @ObservationIgnored var needsAlarmEvaluation = false
    @ObservationIgnored var walkOrigins: [UUID: GeoPoint] = [:]
    @ObservationIgnored var lastAlarmLocationCheck = Date.distantPast

    // Routenplanung
    var planOrigin: Place = .currentLocation
    var planDestination: Place?
    /// `nil` = jetzt.
    var planDate: Date?
    var planArriveBy = false
    var planResults: [Journey] = []
    var planLoading = false
    var planLoadingMore = false
    var planError: String?
    @ObservationIgnored var planGeneration = 0
    var tripOptions: TripOptions
    var savedPlaces: [SavedPlace]
    var recentPlaces: [Place]

    // Navigation
    var navigation: NavigationSession?
    var navState: NavState?
    var navProblems: [NavProblem] = []
    @ObservationIgnored var navAlternativeSource: NavigationSession?
    var navAlternatives: [Journey] = []
    var navAlternativesLoading = false
    var showNavigation = false
    var showAlternatives = false
    var walkGuide: WalkGuide?
    @ObservationIgnored var navLegGeometry: [Int: LegGeometry] = [:]
    @ObservationIgnored var navLastAlong: [Int: Double] = [:]
    @ObservationIgnored var navLastRefresh = Date.distantPast
    @ObservationIgnored var navRefreshing = false
    @ObservationIgnored var navAnnounced: Set<String> = []
    @ObservationIgnored var navAlerted: Set<String> = []
    @ObservationIgnored var navOffRouteCount = 0
    @ObservationIgnored var navLastReroute = Date.distantPast
    @ObservationIgnored var navSmoothedDelta: TimeInterval?
    @ObservationIgnored var navMissedLeg: Int?
    @ObservationIgnored var navAwaySince: Date?
    @ObservationIgnored var navWalkRouteLoading: Int?
    @ObservationIgnored var navLateProblem: NavProblem?
    @ObservationIgnored var navExitAlarm: (leg: Int, fire: Date, id: UUID?)?
    @ObservationIgnored var navLastAnnouncedArrival: Date?
    @ObservationIgnored var navActivitySignature = ""
    @ObservationIgnored var navLastActivityUpdate = Date.distantPast
    let speech = SpeechService()

    // Systemzustand
    private(set) var liveActivityIDs: Set<String> = []
    var toast: Toast?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private(set) var isActive = false

    let location = LocationService()
    let client = VRRClient()

    init() {
        SharedStore.removeLegacyData()
        settings = SharedStore.settings
        favoriteLines = SharedStore.favoriteLines
        favoriteStops = SharedStore.favoriteStops
        recentStops = SharedStore.recentStops
        checkIn = SharedStore.checkIn
        alarms = SharedStore.alarms.filter { $0.isActive() || ($0.firedAt ?? .distantPast) > Date().addingTimeInterval(-3_600) }
        nearbyStops = SharedStore.nearbyStops
        tripOptions = SharedStore.tripOptions
        savedPlaces = SharedStore.savedPlaces
        recentPlaces = SharedStore.recentPlaces
        herePhase = location.isDenied ? .denied : (location.status == .notDetermined ? .needsPermission : .locating)

        location.onUpdate = { [weak self] location in
            self?.handleLocation(location)
        }
        location.onAuthorizationChange = { [weak self] status in
            guard let self else { return }
            switch status {
            case .denied, .restricted: self.herePhase = .denied
            case .notDetermined: self.herePhase = .needsPermission
            default: if self.herePhase == .needsPermission || self.herePhase == .denied { self.herePhase = .locating }
            }
        }
        if let checkIn, checkIn.isFinished { self.checkIn = nil; SharedStore.checkIn = nil }
        liveActivityIDs = LiveActivityService.activeIDs
        restoreNavigation()
        updateBackgroundLocation()
    }

    // MARK: Lifecycle

    func becameActive() {
        isActive = true
        if settings.hasOnboarded { location.start() }
        liveActivityIDs = LiveActivityService.activeIDs
        Task {
            await LiveActivityService.endExpired()
            await refreshCheckIn()
            await tickNavigation()
            liveActivityIDs = LiveActivityService.activeIDs
            await evaluateAlarms()
        }
        if let point = location.point { Task { await refreshNearby(around: point, force: false) } }
        Task { await loadMessages(force: false) }
        startHeartbeat()
    }

    func movedToBackground() {
        isActive = false
        heartbeat?.cancel()
        heartbeat = nil
        updateBackgroundLocation()
        if !location.isInBackgroundMode { location.stop() }
        scheduleBackgroundRefresh()
    }

    func finishOnboarding() {
        settings.hasOnboarded = true
        location.start()
    }

    /// Regelmäßige Aktualisierung von Fahrt und Weckern, solange die App sichtbar ist.
    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { return }
                tick += 1
                if self.checkIn != nil, tick % 2 == 0 { await self.refreshCheckIn() }
                await self.tickNavigation()
                await self.evaluateAlarms()
                if tick % 30 == 0 { await self.loadMessages(force: false) }
            }
        }
    }

    /// Standort im Hintergrund nur, wenn eine Fahrt oder ein Standort-Wecker ihn braucht.
    func updateBackgroundLocation() {
        let trip = (checkIn != nil || navigation != nil) && settings.gpsTracking
        let locationAlarms = alarms.filter { $0.isActive() && $0.usesLocation && $0.kind != .exit }
        let needed = trip || !locationAlarms.isEmpty
        location.setBackgroundTracking(needed && location.isAuthorized)

        var precise = trip || isActive
        if !precise, let point = location.point {
            precise = locationAlarms.contains { alarm in
                guard let target = alarm.targetCoordinate else { return false }
                return point.distance(to: target) < max(2_000, alarm.radius * 3)
            }
        }
        if navigation != nil, location.isAuthorized {
            location.setPrecision(.turnByTurn)
        } else {
            location.setPrecision(precise ? .navigation : .coarse)
        }
    }

    // MARK: Hier – Standort & nächste Haltestelle

    var hereStop: Stop? {
        guard let hereStopID else { return nil }
        return nearbyStops.first(where: { $0.id == hereStopID })
            ?? favoriteStops.first(where: { $0.id == hereStopID })
            ?? recentStops.first(where: { $0.id == hereStopID })
    }

    private func handleLocation(_ location: CLLocation) {
        let point = GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        if checkIn != nil { handleTripLocation(location) }
        if navigation != nil { handleNavigationLocation(location) }
        handleAlarmLocation(point)
        guard isActive else { return }
        if herePhase == .locating || herePhase == .needsPermission || herePhase == .denied { herePhase = .searching }
        updateDistances(from: point)
        Task { await refreshNearby(around: point, force: false) }
    }

    private func updateDistances(from point: GeoPoint) {
        guard !nearbyStops.isEmpty else { return }
        var updated = nearbyStops
        for index in updated.indices {
            if let coordinate = updated[index].coordinate { updated[index].distance = point.distance(to: coordinate) }
        }
        updated.sort { ($0.distance ?? .infinity) < ($1.distance ?? .infinity) }
        if updated.map(\.id) != nearbyStops.map(\.id)
            || zip(updated, nearbyStops).contains(where: { abs(($0.distance ?? 0) - ($1.distance ?? 0)) > 10 }) {
            nearbyStops = updated
        }
        if !stopPinnedByUser, let nearest = updated.first, nearest.id != hereStopID,
           let currentDistance = hereStop?.distance, let newDistance = nearest.distance,
           newDistance + 25 < currentDistance {
            selectHereStop(nearest, byUser: false)
        }
    }

    func refreshNearby(around point: GeoPoint, force: Bool) async {
        if !force, let last = lastNearbyQuery,
           last.point.distance(to: point) < 120, Date().timeIntervalSince(last.date) < 180,
           !nearbyStops.isEmpty {
            return
        }
        lastNearbyQuery = (point, .now)
        if nearbyStops.isEmpty { herePhase = .searching }
        do {
            var stops = try await client.nearbyStops(around: point, radius: settings.searchRadius, limit: 25)
            if stops.isEmpty {
                stops = try await client.nearbyStops(around: point, radius: 3_000, limit: 10)
            }
            nearbyStops = stops
            SharedStore.nearbyStops = Array(stops.prefix(10))
            guard let nearest = stops.first else {
                herePhase = .noStops
                return
            }
            herePhase = .ready
            if !stopPinnedByUser || hereStop == nil {
                selectHereStop(nearest, byUser: false)
            } else if let hereStop {
                await loadBoard(for: hereStop)
            }
            await preloadPreviews()
        } catch is CancellationError {
        } catch {
            if nearbyStops.isEmpty { herePhase = .failed(error.localizedDescription) }
            DebugLogger.shared.log("Nearby error: \(error)")
        }
    }

    func retryHere() {
        location.start()
        if let point = location.point {
            Task { await refreshNearby(around: point, force: true) }
        } else {
            herePhase = location.isDenied ? .denied : .locating
        }
    }

    func selectHereStop(_ stop: Stop, byUser: Bool) {
        let changed = hereStopID != stop.id
        hereStopID = stop.id
        if byUser { stopPinnedByUser = stop.id != nearbyStops.first?.id }
        if changed || boards[stop.id]?.updatedAt == nil {
            Task { await loadBoard(for: stop) }
        }
    }

    func resetToNearestStop() {
        stopPinnedByUser = false
        if let nearest = nearbyStops.first { selectHereStop(nearest, byUser: false) }
    }

    private func preloadPreviews() async {
        let stops = nearbyStops.prefix(6).filter { $0.id != hereStopID && boards[$0.id]?.updatedAt == nil }
        await withTaskGroup(of: Void.self) { group in
            for stop in stops {
                group.addTask { await self.loadBoard(for: stop, limit: 20) }
            }
        }
    }

    // MARK: Boards

    func board(for stop: Stop) -> StopBoard {
        boards[stop.id] ?? .empty
    }

    private func boardObject(for stop: Stop) -> StopBoard {
        if let board = boards[stop.id] { return board }
        let board = StopBoard()
        boards[stop.id] = board
        return board
    }

    func loadBoard(for stop: Stop, limit: Int = 50) async {
        let board = boardObject(for: stop)
        guard !board.isLoading else { return }
        board.isLoading = true
        defer { board.isLoading = false }
        do {
            let departures = try await client.departures(for: stop, limit: limit)
            if departures != board.departures { board.departures = departures }
            board.updatedAt = .now
            if board.error != nil { board.error = nil }
            if !departures.isEmpty {
                SharedStore.saveSnapshot(BoardSnapshot(stop: stop, departures: Array(departures.prefix(20)), updatedAt: .now))
            }
            await LiveActivityService.updateMatching(departures)
            syncAlarmDepartures(with: departures)
        } catch is CancellationError {
        } catch {
            board.error = error.localizedDescription
            DebugLogger.shared.log("Board \(stop.id) error: \(error)")
        }
    }

    func isBoardStale(_ stop: Stop, maxAge: TimeInterval? = nil) -> Bool {
        guard let updated = boards[stop.id]?.updatedAt else { return true }
        return Date().timeIntervalSince(updated) >= (maxAge ?? Double(max(15, settings.refreshSeconds)))
    }

    // MARK: Steig-Erkennung

    /// Ermittelt anhand der Steig-Koordinaten des VRR den Steig, an dem du stehst.
    /// Streng: Nur wenn du wirklich an einem Steig stehst. „Wahrscheinlich“ nur, wenn du sehr nah dran bist.
    func detectedPlatform(for stop: Stop, departures: [Departure]) -> PlatformMatch? {
        guard settings.detectPlatform,
              let current = location.current,
              current.horizontalAccuracy > 0, current.horizontalAccuracy <= 35,
              Date().timeIntervalSince(current.timestamp) < 60 else { return nil }
        let point = GeoPoint(latitude: current.coordinate.latitude, longitude: current.coordinate.longitude)
        if let stopCoordinate = stop.coordinate, point.distance(to: stopCoordinate) > 200 { return nil }

        var platforms: [String: GeoPoint] = [:]
        for departure in departures {
            if let platform = departure.platform, let coordinate = platform.coordinate, platforms[platform.label] == nil {
                platforms[platform.label] = coordinate
            }
        }
        guard !platforms.isEmpty else { return nil }
        let ranked = platforms
            .map { (label: $0.key, distance: point.distance(to: $0.value)) }
            .sorted { $0.distance < $1.distance }
        guard let best = ranked.first else { return nil }
        let accuracy = current.horizontalAccuracy
        // Weiter als 35 m vom nächsten Steig entfernt: Du stehst an keinem Steig.
        guard best.distance <= 35 else { return nil }
        let margin = ranked.count > 1 ? ranked[1].distance - best.distance : .infinity
        let clearlyClosest = margin >= max(6, accuracy * 0.5)
        let confident = best.distance <= min(20, max(10, accuracy * 0.8)) && clearlyClosest
        // „Wahrscheinlich“ nur sehr nah dran und mit erkennbarem Abstand zum Nachbarsteig.
        guard confident || (best.distance <= 25 && margin >= 4) else { return nil }
        return PlatformMatch(label: best.label, distance: best.distance, isConfident: confident)
    }

    // MARK: Fahrtverlauf

    func route(for departure: Departure) async -> [JourneyStop] {
        do {
            return try await client.route(for: departure)
        } catch {
            DebugLogger.shared.log("Route error: \(error)")
            return []
        }
    }

    /// Aktualisierte Version einer Abfahrt aus dem Live-Board.
    func latest(_ departure: Departure) -> Departure {
        boards[departure.stop.id]?.departures.first(where: { $0.id == departure.id }) ?? departure
    }

    /// Nächste Abfahrten derselben Linie in dieselbe Richtung ab derselben Haltestelle.
    func followingDepartures(like departure: Departure, limit: Int = 4) -> [Departure] {
        board(for: departure.stop).departures
            .filter { $0.id != departure.id && $0.time > departure.time.addingTimeInterval(-30) && FavoriteLine(departure: departure).matches($0) }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: Favoriten

    func isPinned(_ departure: Departure) -> Bool {
        favoriteLines.contains { $0.stop.id == departure.stop.id && $0.matches(departure) }
    }

    func togglePin(_ departure: Departure) {
        if let index = favoriteLines.firstIndex(where: { $0.stop.id == departure.stop.id && $0.matches(departure) }) {
            favoriteLines.remove(at: index)
            showToast("Linie \(departure.line) gelöst", symbol: "pin.slash")
        } else {
            favoriteLines.append(FavoriteLine(departure: departure))
            showToast("\(departure.line) → \(departure.destination) angepinnt", symbol: "pin.fill")
        }
        saveFavorites()
        haptic(.success)
    }

    func unpin(_ favorite: FavoriteLine) {
        favoriteLines.removeAll { $0.id == favorite.id }
        saveFavorites()
    }

    func saveFavorites() {
        SharedStore.favoriteLines = favoriteLines
        SharedStore.favoriteStops = favoriteStops
        WidgetCenter.shared.reloadAllTimelines()
    }

    func pinnedLines(at stop: Stop) -> [FavoriteLine] {
        favoriteLines.filter { $0.stop.id == stop.id }
    }

    func isFavorite(_ stop: Stop) -> Bool {
        favoriteStops.contains { $0.id == stop.id }
    }

    func toggleFavorite(_ stop: Stop) {
        if isFavorite(stop) {
            favoriteStops.removeAll { $0.id == stop.id }
            showToast("\(stop.name) entfernt", symbol: "star.slash")
        } else {
            var clean = stop
            clean.distance = nil
            favoriteStops.append(clean)
            showToast("\(stop.name) gemerkt", symbol: "star.fill")
        }
        saveFavorites()
        haptic(.success)
    }

    func remember(_ stop: Stop) {
        var clean = stop
        clean.distance = nil
        recentStops.removeAll { $0.id == stop.id }
        recentStops.insert(clean, at: 0)
        recentStops = Array(recentStops.prefix(12))
        SharedStore.recentStops = recentStops
    }

    func clearRecents() {
        recentStops = []
        SharedStore.recentStops = []
    }

    /// Alle Haltestellen mit angepinnten Linien oder als Favorit.
    var myStops: [Stop] {
        var seen = Set<String>()
        let candidates: [Stop] = favoriteLines.map(\.stop) + favoriteStops
        return candidates.filter { seen.insert($0.id).inserted }
    }

    func refreshMine() async {
        await withTaskGroup(of: Void.self) { group in
            for stop in myStops where isBoardStale(stop) {
                group.addTask { await self.loadBoard(for: stop, limit: 40) }
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Kandidaten für Suchvorschläge und Deep Links.
    var knownStops: [Stop] {
        nearbyStops + favoriteStops + favoriteLines.map(\.stop) + recentStops
    }

    // MARK: Verfolgen

    func isTracking(_ departure: Departure) -> Bool {
        liveActivityIDs.contains(departure.id)
    }

    func toggleTracking(_ departure: Departure) async {
        if isTracking(departure) {
            await LiveActivityService.end(departure.id)
            showToast("Live-Aktivität beendet", symbol: "stop.circle")
        } else {
            do {
                try await LiveActivityService.start(departure: departure, checkIn: checkIn?.departure.id == departure.id ? checkIn : nil)
                showToast("Auf dem Sperrbildschirm & in der Dynamic Island", symbol: "iphone.gen3.radiowaves.left.and.right")
                haptic(.success)
            } catch {
                showToast(error.localizedDescription, symbol: "exclamationmark.triangle.fill")
                haptic(.error)
            }
        }
        liveActivityIDs = LiveActivityService.activeIDs
    }

    func refreshLiveActivityIDs() {
        liveActivityIDs = LiveActivityService.activeIDs
    }

    // MARK: Hintergrund

    func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: "eu.rjuhas.abfahrt.refresh")
        let soon = checkIn != nil || navigation != nil || alarms.contains { $0.isActive() }
        request.earliestBeginDate = Date(timeIntervalSinceNow: soon ? 5 * 60 : 20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func performBackgroundRefresh() async {
        defer { scheduleBackgroundRefresh() }
        await refreshCheckIn()
        if navigation != nil { await refreshNavigation(force: true) }
        for activity in LiveActivityService.activeIDs {
            if let stop = boards.values.flatMap(\.departures).first(where: { $0.id == activity })?.stop {
                await loadBoard(for: stop)
            }
        }
        await evaluateAlarms()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Deep Links

    func handle(_ url: URL) {
        guard url.scheme == "abfahrt" else { return }
        switch url.host {
        case "trip":
            if checkIn != nil { showTrip = true }
        case "navigation":
            if navigation != nil { showNavigation = true }
        case "alternatives":
            if navigation != nil {
                showNavigation = true
                Task { await searchAlternatives(automatic: false); showAlternatives = true }
            }
        case "route":
            selectedTab = .route
        case "pinned", "mine":
            selectedTab = .mine
        case "stop":
            let id = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
            if let stop = knownStops.first(where: { $0.id == id }) ?? SharedStore.snapshot(for: id)?.stop {
                presentedStop = stop
            }
        case "departure":
            if checkIn != nil { showTrip = true } else { selectedTab = .here }
        default:
            break
        }
    }

    // MARK: Reset

    func resetAll() async {
        for alarm in alarms { cancelSystemAlarm(alarm) }
        await LiveActivityService.end()
        await endNavigation()
        SharedStore.resetAll()
        savedPlaces = []
        recentPlaces = []
        tripOptions = TripOptions()
        favoriteLines = []
        favoriteStops = []
        recentStops = []
        alarms = []
        checkIn = nil
        tripLive = nil
        tripStreet = nil
        settings = .standard
        settings.hasOnboarded = true
        updateBackgroundLocation()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Feedback

    func showToast(_ text: String, symbol: String) {
        let toast = Toast(text: text, symbol: symbol)
        withAnimation(.spring(duration: 0.4)) { self.toast = toast }
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if self.toast?.id == toast.id {
                withAnimation(.easeOut(duration: 0.3)) { self.toast = nil }
            }
        }
    }

    func haptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard settings.hapticsEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var symbol: String
}
