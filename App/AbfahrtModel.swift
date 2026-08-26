import BackgroundTasks
import CoreLocation
import Foundation
import Observation
import UIKit
import WidgetKit

@MainActor
@Observable
final class AbfahrtModel {
    var settings: AppSettings
    var selectedTab: AppTab = .nearby
    var favorites: [TransitStop]
    var recentStops: [TransitStop]
    var pinnedStopID: String?
    var reminders: [DepartureReminder]

    var nearbyStops: [TransitStop] = []
    var nearbyPreviews: [String: [Departure]] = [:]
    var departureCache: [String: [Departure]] = [:]
    var favoriteBoards: [String: [Departure]] = [:]
    var lineSearchResults: [TransitLine] = []
    var lineStopsCache: [String: [TransitStop]] = [:]

    var isLoadingNearby = false
    var isLoadingFavorites = false
    var nearbyError: String?
    var lastNearbyRefresh: Date?
    var deepLinkedStop: TransitStop?

    let locationService = LocationService()
    let alarmService = DepartureAlarmService.shared
    let liveActivityService = DepartureLiveActivityService.shared

    init() {
        settings = SharedStore.loadSettings()
        favorites = SharedStore.loadFavorites()
        recentStops = SharedStore.loadRecentStops()
        pinnedStopID = SharedStore.pinnedStopID
        reminders = SharedStore.loadReminders().filter { $0.departureDate > Date().addingTimeInterval(-3_600) }
        DebugLogger.shared.load()
        DebugLogger.shared.log("App data loaded: \(favorites.count) favorites, \(reminders.count) reminders")
        SharedStore.saveReminders(reminders)
    }

    var client: EFAClient { EFAClient(baseURL: settings.apiBaseURL) }

    var pinnedStop: TransitStop? {
        favorites.first(where: { $0.id == pinnedStopID })
            ?? recentStops.first(where: { $0.id == pinnedStopID })
    }

    func saveSettings() {
        SharedStore.saveSettings(settings)
    }

    func completeOnboarding() {
        settings.hasCompletedOnboarding = true
        saveSettings()
    }

    func refreshNearby(forceLocation: Bool = false) async {
        guard !isLoadingNearby else { return }
        isLoadingNearby = true
        nearbyError = nil
        defer { isLoadingNearby = false }

        do {
            if forceLocation { locationService.invalidateCache() }
            let location = try await locationService.locate()
            let stops = try await client.nearbyStops(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                radius: settings.nearbyRadius
            )
            nearbyStops = stops
            lastNearbyRefresh = .now
            DebugLogger.shared.log("Nearby loaded: \(stops.count) stops in \(Int(settings.nearbyRadius))m")
            await preloadDepartures(for: Array(stops.prefix(7)))
        } catch {
            nearbyError = error.localizedDescription
            DebugLogger.shared.log("Nearby error: \(error)")
        }
    }

    func preloadDepartures(for stops: [TransitStop]) async {
        let api = client
        let results = await withTaskGroup(of: (String, [Departure]).self, returning: [(String, [Departure])].self) { group in
            for stop in stops {
                group.addTask {
                    let departures = (try? await api.departures(for: stop, limit: 6)) ?? []
                    return (stop.id, Array(departures.prefix(3)))
                }
            }
            var values: [(String, [Departure])] = []
            for await value in group { values.append(value) }
            return values
        }
        for (id, departures) in results {
            nearbyPreviews[id] = departures
            if !departures.isEmpty { departureCache[id] = departures }
        }
    }

    func departures(for stop: TransitStop, force: Bool = true) async throws -> [Departure] {
        if !force, let cached = departureCache[stop.id], !cached.isEmpty { return cached }
        let departures = try await client.departures(for: stop, limit: settings.maxDepartures)
        departureCache[stop.id] = departures
        if favorites.contains(where: { $0.id == stop.id }) { favoriteBoards[stop.id] = departures }
        if stop.id == pinnedStopID {
            writeWidgetSnapshot(stop: stop, departures: departures)
        }
        await liveActivityService.updateMatchingDepartures(departures)
        return departures
    }

    func details(for departure: Departure) async throws -> Departure {
        try await client.details(for: departure)
    }

    func searchStops(_ query: String) async throws -> [TransitStop] {
        try await client.searchStops(query: query)
    }

    func searchLines(_ query: String) async throws -> [TransitLine] {
        let lines = try await client.searchLines(query: query)
        lineSearchResults = lines
        return lines
    }

    func stops(for line: TransitLine) async throws -> [TransitStop] {
        if let cached = lineStopsCache[line.id] { return cached }
        let stops = try await client.stops(for: line)
        lineStopsCache[line.id] = stops
        return stops
    }

    func remember(_ stop: TransitStop) {
        recentStops.removeAll(where: { $0.id == stop.id })
        recentStops.insert(stop, at: 0)
        recentStops = Array(recentStops.prefix(20))
        SharedStore.saveRecentStops(recentStops)
    }

    func isFavorite(_ stop: TransitStop) -> Bool {
        favorites.contains(where: { $0.id == stop.id })
    }

    func toggleFavorite(_ stop: TransitStop) {
        if let index = favorites.firstIndex(where: { $0.id == stop.id }) {
            favorites.remove(at: index)
            if pinnedStopID == stop.id {
                pinnedStopID = favorites.first?.id
                SharedStore.pinnedStopID = pinnedStopID
            }
        } else {
            favorites.append(stop)
            if pinnedStopID == nil {
                pinnedStopID = stop.id
                SharedStore.pinnedStopID = stop.id
            }
        }
        SharedStore.saveFavorites(favorites)
        WidgetCenter.shared.reloadAllTimelines()
        haptic(.success)
    }

    func pinForWidget(_ stop: TransitStop) {
        if !isFavorite(stop) { favorites.append(stop) }
        pinnedStopID = stop.id
        SharedStore.pinnedStopID = stop.id
        SharedStore.saveFavorites(favorites)
        if let departures = departureCache[stop.id] { writeWidgetSnapshot(stop: stop, departures: departures) }
        WidgetCenter.shared.reloadAllTimelines()
        haptic(.success)
    }

    func refreshFavorites() async {
        guard !isLoadingFavorites else { return }
        isLoadingFavorites = true
        defer { isLoadingFavorites = false }
        let api = client
        let stops = favorites
        let results = await withTaskGroup(of: (TransitStop, [Departure]).self, returning: [(TransitStop, [Departure])].self) { group in
            for stop in stops {
                group.addTask {
                    ((stop), (try? await api.departures(for: stop, limit: 12)) ?? [])
                }
            }
            var values: [(TransitStop, [Departure])] = []
            for await value in group { values.append(value) }
            return values
        }
        for (stop, departures) in results {
            favoriteBoards[stop.id] = departures
            departureCache[stop.id] = departures
            if stop.id == pinnedStopID { writeWidgetSnapshot(stop: stop, departures: departures) }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func addReminder(_ reminder: DepartureReminder) {
        reminders.removeAll(where: { $0.id == reminder.id })
        reminders.append(reminder)
        reminders.sort { $0.fireDate < $1.fireDate }
        SharedStore.saveReminders(reminders)
    }

    func cancelReminder(_ reminder: DepartureReminder) {
        alarmService.cancel(id: reminder.id)
        reminders.removeAll(where: { $0.id == reminder.id })
        SharedStore.saveReminders(reminders)
    }

    func clearAllUserData() {
        for reminder in reminders { alarmService.cancel(id: reminder.id) }
        settings = .standard
        favorites = []
        recentStops = []
        reminders = []
        pinnedStopID = nil
        nearbyPreviews = [:]
        departureCache = [:]
        favoriteBoards = [:]
        SharedStore.resetUserData()
        WidgetCenter.shared.reloadAllTimelines()
        haptic(.warning)
        DebugLogger.shared.log("User data reset")
    }

    func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: "eu.rjuhas.abfahrt.refresh")
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            DebugLogger.shared.log("Background refresh submit error: \(error)")
        }
    }

    func performBackgroundRefresh() async {
        defer { scheduleBackgroundRefresh() }
        guard let stop = pinnedStop else { return }
        do {
            let departures = try await client.departures(for: stop, limit: 12)
            departureCache[stop.id] = departures
            writeWidgetSnapshot(stop: stop, departures: departures)
            await liveActivityService.updateMatchingDepartures(departures)
            WidgetCenter.shared.reloadAllTimelines()
            DebugLogger.shared.log("Background refresh succeeded")
        } catch {
            DebugLogger.shared.log("Background refresh failed: \(error)")
        }
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme == "abfahrt" else { return }
        let components = [url.host].compactMap { $0 } + url.pathComponents.filter { $0 != "/" }
        guard components.first == "stop", components.count > 1 else { return }
        let id = components[1].removingPercentEncoding ?? components[1]
        if let stop = (favorites + recentStops + nearbyStops).first(where: { $0.id == id }) {
            deepLinkedStop = stop
            selectedTab = .nearby
        }
    }

    func haptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard settings.hapticsEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    private func writeWidgetSnapshot(stop: TransitStop, departures: [Departure]) {
        SharedStore.saveWidgetSnapshot(
            WidgetBoardSnapshot(
                stop: stop,
                departures: Array(departures.prefix(8)),
                updatedAt: .now,
                sourceLabel: settings.apiBaseURL.contains("openservice-test") ? "VRR OpenService" : "VRR Live"
            )
        )
    }
}
