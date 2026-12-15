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
    case mine
    case search
}

/// Live-Board einer Haltestelle.
struct StopBoard: Equatable {
    var departures: [Departure] = []
    var updatedAt: Date?
    var isLoading = false
    var error: String?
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
    private(set) var favoriteLines: [FavoriteLine]
    private(set) var favoriteStops: [Stop]
    private(set) var recentStops: [Stop]
    private(set) var checkIn: CheckIn?
    private(set) var reminders: [DepartureReminder]

    // Navigation
    var selectedTab: AppTab = .here
    var presentedStop: Stop?
    var showTrip = false
    var showSettings = false

    // Hier
    private(set) var herePhase: HerePhase = .locating
    private(set) var nearbyStops: [Stop] = []
    private(set) var hereStopID: String?
    private(set) var stopPinnedByUser = false
    private(set) var boards: [String: StopBoard] = [:]
    private var lastNearbyQuery: (point: GeoPoint, date: Date)?

    // Systemzustand
    private(set) var liveActivityIDs: Set<String> = []
    var toast: Toast?

    let location = LocationService()
    let client = VRRClient()

    init() {
        SharedStore.removeLegacyData()
        settings = SharedStore.settings
        favoriteLines = SharedStore.favoriteLines
        favoriteStops = SharedStore.favoriteStops
        recentStops = SharedStore.recentStops
        checkIn = SharedStore.checkIn
        reminders = SharedStore.reminders.filter { $0.eventDate > Date().addingTimeInterval(-3_600) }
        nearbyStops = SharedStore.nearbyStops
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
    }

    // MARK: Lifecycle

    func becameActive() {
        if settings.hasOnboarded { location.start() }
        liveActivityIDs = LiveActivityService.activeIDs
        Task {
            await LiveActivityService.endExpired()
            await refreshCheckIn()
            liveActivityIDs = LiveActivityService.activeIDs
        }
        if let point = location.point { Task { await refreshNearby(around: point, force: false) } }
    }

    func movedToBackground() {
        location.stop()
        scheduleBackgroundRefresh()
    }

    func finishOnboarding() {
        settings.hasOnboarded = true
        location.start()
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
            || zip(updated, nearbyStops).contains(where: { abs(($0.distance ?? 0) - ($1.distance ?? 0)) > 4 }) {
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
        if changed || boards[stop.id] == nil {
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
                group.addTask { await self.loadBoard(for: stop, limit: 12) }
            }
        }
    }

    // MARK: Boards

    func board(for stop: Stop) -> StopBoard {
        boards[stop.id] ?? StopBoard()
    }

    func loadBoard(for stop: Stop, limit: Int = 50) async {
        var board = boards[stop.id] ?? StopBoard()
        guard !board.isLoading else { return }
        board.isLoading = true
        boards[stop.id] = board
        do {
            let departures = try await client.departures(for: stop, limit: limit)
            board.departures = departures
            board.updatedAt = .now
            board.error = nil
            if !departures.isEmpty {
                SharedStore.saveSnapshot(BoardSnapshot(stop: stop, departures: Array(departures.prefix(20)), updatedAt: .now))
            }
            await LiveActivityService.updateMatching(departures)
        } catch is CancellationError {
        } catch {
            board.error = error.localizedDescription
            DebugLogger.shared.log("Board \(stop.id) error: \(error)")
        }
        board.isLoading = false
        boards[stop.id] = board
    }

    func isBoardStale(_ stop: Stop) -> Bool {
        guard let updated = boards[stop.id]?.updatedAt else { return true }
        return Date().timeIntervalSince(updated) >= Double(max(15, settings.refreshSeconds))
    }

    // MARK: Steig-Erkennung

    /// Ermittelt anhand der Steig-Koordinaten des VRR den Steig, an dem du stehst.
    func detectedPlatform(for stop: Stop, departures: [Departure]) -> PlatformMatch? {
        guard settings.detectPlatform,
              let current = location.current, current.horizontalAccuracy < 65,
              Date().timeIntervalSince(current.timestamp) < 120 else { return nil }
        let point = GeoPoint(latitude: current.coordinate.latitude, longitude: current.coordinate.longitude)
        if let stopCoordinate = stop.coordinate, point.distance(to: stopCoordinate) > 350 { return nil }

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
        guard let best = ranked.first, best.distance < 90 else { return nil }
        let margin = ranked.count > 1 ? ranked[1].distance - best.distance : .infinity
        let confident = ranked.count == 1 || (margin > max(6, current.horizontalAccuracy * 0.4) && best.distance < 45)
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
        SharedStore.favoriteLines = favoriteLines
        WidgetCenter.shared.reloadAllTimelines()
        haptic(.success)
    }

    func unpin(_ favorite: FavoriteLine) {
        favoriteLines.removeAll { $0.id == favorite.id }
        SharedStore.favoriteLines = favoriteLines
        WidgetCenter.shared.reloadAllTimelines()
    }

    func moveFavoriteLines(from source: IndexSet, to destination: Int) {
        favoriteLines.move(fromOffsets: source, toOffset: destination)
        SharedStore.favoriteLines = favoriteLines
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
        SharedStore.favoriteStops = favoriteStops
        WidgetCenter.shared.reloadAllTimelines()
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
            for stop in myStops {
                group.addTask { await self.loadBoard(for: stop, limit: 40) }
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Einchecken

    func startCheckIn(_ departure: Departure, route: [JourneyStop]) async {
        if let old = checkIn?.exitAlarmID { AlarmService.cancel(old) }
        let value = CheckIn(departure: departure, route: route, exitStopID: nil, exitAlarmID: nil, checkedInAt: .now)
        checkIn = value
        SharedStore.checkIn = value
        haptic(.success)
        do {
            try await LiveActivityService.start(departure: departure, checkIn: value)
        } catch {
            DebugLogger.shared.log("Check-in live activity: \(error)")
        }
        liveActivityIDs = LiveActivityService.activeIDs
        WidgetCenter.shared.reloadAllTimelines()
        showTrip = true
    }

    func setExit(_ stop: JourneyStop?) async {
        guard var value = checkIn else { return }
        if let alarm = value.exitAlarmID {
            AlarmService.cancel(alarm)
            reminders.removeAll { $0.id == alarm }
        }
        value.exitStopID = stop?.id
        value.exitAlarmID = nil
        if let stop, let arrival = stop.arrival {
            let fire = arrival.addingTimeInterval(TimeInterval(-settings.exitAlertMinutes * 60))
            do {
                let reminder = try await AlarmService.schedule(
                    title: "Ausstieg \(stop.name)",
                    alertTitle: "Gleich aussteigen: \(stop.name)",
                    subtitle: "\(value.departure.line) → \(value.departure.destination)",
                    line: value.departure.line,
                    mode: value.departure.mode,
                    departureID: value.departure.id,
                    eventDate: arrival,
                    fireDate: fire
                )
                value.exitAlarmID = reminder.id
                reminders.append(reminder)
                showToast("Wecker \(settings.exitAlertMinutes) Min vor \(stop.name)", symbol: "alarm.fill")
            } catch {
                showToast(error.localizedDescription, symbol: "exclamationmark.triangle.fill")
            }
        }
        SharedStore.reminders = reminders
        checkIn = value
        SharedStore.checkIn = value
        haptic(.success)
        await LiveActivityService.update(departure: value.departure, checkIn: value)
    }

    func checkOut() async {
        if let alarm = checkIn?.exitAlarmID { AlarmService.cancel(alarm) }
        let id = checkIn?.departure.id
        checkIn = nil
        SharedStore.checkIn = nil
        showTrip = false
        await LiveActivityService.end(id)
        liveActivityIDs = LiveActivityService.activeIDs
        WidgetCenter.shared.reloadAllTimelines()
        haptic(.success)
    }

    func refreshCheckIn() async {
        guard var value = checkIn else { return }
        if value.isFinished {
            await checkOut()
            return
        }
        if let latest = try? await client.departures(for: value.departure.stop, limit: 60)
            .first(where: { $0.id == value.departure.id }) {
            value.departure = latest
        }
        let freshRoute = await self.route(for: value.departure)
        if !freshRoute.isEmpty {
            let exitStopID = value.exitStopID
            value.route = freshRoute
            if let exitStopID, !freshRoute.contains(where: { $0.id == exitStopID }) { value.exitStopID = nil }
        }
        checkIn = value
        SharedStore.checkIn = value
        await LiveActivityService.update(departure: value.departure, checkIn: value)
    }

    // MARK: Verfolgen & Wecker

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

    func reminder(for departure: Departure) -> DepartureReminder? {
        reminders.first { $0.departureID == departure.id && $0.fireDate > .now && $0.id != checkIn?.exitAlarmID }
    }

    func scheduleReminder(for departure: Departure, minutes: Int) async {
        let fire = departure.time.addingTimeInterval(TimeInterval(-minutes * 60))
        do {
            let reminder = try await AlarmService.schedule(
                title: "\(departure.line) → \(departure.destination)",
                alertTitle: "\(departure.line) fährt in \(minutes) Min",
                subtitle: [departure.stop.name, departure.platformText].compactMap { $0 }.joined(separator: " · "),
                line: departure.line,
                mode: departure.mode,
                departureID: departure.id,
                eventDate: departure.time,
                fireDate: fire
            )
            reminders.append(reminder)
            SharedStore.reminders = reminders
            settings.reminderLeadMinutes = minutes
            showToast("Wecker um \(Formatting.clock(fire))", symbol: "alarm.fill")
            haptic(.success)
        } catch {
            showToast(error.localizedDescription, symbol: "exclamationmark.triangle.fill")
            haptic(.error)
        }
    }

    func cancelReminder(_ reminder: DepartureReminder) {
        AlarmService.cancel(reminder.id)
        reminders.removeAll { $0.id == reminder.id }
        SharedStore.reminders = reminders
        showToast("Wecker gelöscht", symbol: "alarm")
    }

    // MARK: Hintergrund

    func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: "eu.rjuhas.abfahrt.refresh")
        request.earliestBeginDate = Date(timeIntervalSinceNow: checkIn == nil ? 20 * 60 : 5 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func performBackgroundRefresh() async {
        defer { scheduleBackgroundRefresh() }
        await refreshCheckIn()
        for activity in LiveActivityService.activeIDs {
            if let stop = boards.values.flatMap(\.departures).first(where: { $0.id == activity })?.stop {
                await loadBoard(for: stop)
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Deep Links

    func handle(_ url: URL) {
        guard url.scheme == "abfahrt" else { return }
        switch url.host {
        case "trip":
            if checkIn != nil { showTrip = true }
        case "pinned":
            selectedTab = .mine
        case "stop":
            let id = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
            let candidates: [Stop] = nearbyStops + favoriteStops + favoriteLines.map(\.stop) + recentStops
            if let stop = candidates.first(where: { $0.id == id }) ?? SharedStore.snapshot(for: id)?.stop {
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
        for reminder in reminders { AlarmService.cancel(reminder.id) }
        await LiveActivityService.end()
        SharedStore.resetAll()
        favoriteLines = []
        favoriteStops = []
        recentStops = []
        reminders = []
        checkIn = nil
        settings = .standard
        settings.hasOnboarded = true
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
