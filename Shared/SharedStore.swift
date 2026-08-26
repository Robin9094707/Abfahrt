import Foundation

enum SharedStore {
    static let appGroup = "group.eu.rjuhas.abfahrt"

    private enum Key {
        static let settings = "settings.v1"
        static let favorites = "favorites.v1"
        static let recentStops = "recentStops.v1"
        static let pinnedStopID = "pinnedStopID.v1"
        static let widgetSnapshot = "widgetSnapshot.v1"
        static let widgetSnapshots = "widgetSnapshots.v2"
        static let reminders = "reminders.v1"
    }

    static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroup) ?? .standard
    }

    static func loadSettings() -> AppSettings {
        load(AppSettings.self, key: Key.settings) ?? .standard
    }

    static func saveSettings(_ settings: AppSettings) {
        save(settings, key: Key.settings)
    }

    static func loadFavorites() -> [TransitStop] {
        (load([TransitStop].self, key: Key.favorites) ?? []).map(\.normalizedCoordinateOrder)
    }

    static func saveFavorites(_ stops: [TransitStop]) {
        save(stops, key: Key.favorites)
    }

    static func loadRecentStops() -> [TransitStop] {
        (load([TransitStop].self, key: Key.recentStops) ?? []).map(\.normalizedCoordinateOrder)
    }

    static func saveRecentStops(_ stops: [TransitStop]) {
        save(stops, key: Key.recentStops)
    }

    static var pinnedStopID: String? {
        get { defaults.string(forKey: Key.pinnedStopID) }
        set { defaults.set(newValue, forKey: Key.pinnedStopID) }
    }

    static func loadWidgetSnapshot() -> WidgetBoardSnapshot? {
        load(WidgetBoardSnapshot.self, key: Key.widgetSnapshot).map(normalizedSnapshot)
    }

    static func saveWidgetSnapshot(_ snapshot: WidgetBoardSnapshot) {
        save(snapshot, key: Key.widgetSnapshot)
        var snapshots = loadWidgetSnapshots()
        snapshots[snapshot.stop.id] = snapshot
        if snapshots.count > 20 {
            let keep = snapshots.values
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(20)
            snapshots = Dictionary(uniqueKeysWithValues: keep.map { ($0.stop.id, $0) })
        }
        save(snapshots, key: Key.widgetSnapshots)
    }

    static func loadWidgetSnapshot(for stopID: String) -> WidgetBoardSnapshot? {
        loadWidgetSnapshots()[stopID].map(normalizedSnapshot)
            ?? loadWidgetSnapshot().flatMap { $0.stop.id == stopID ? $0 : nil }
    }

    static func loadReminders() -> [DepartureReminder] {
        load([DepartureReminder].self, key: Key.reminders) ?? []
    }

    static func saveReminders(_ reminders: [DepartureReminder]) {
        save(reminders, key: Key.reminders)
    }

    static func resetUserData() {
        [Key.settings, Key.favorites, Key.recentStops, Key.pinnedStopID, Key.widgetSnapshot, Key.widgetSnapshots, Key.reminders]
            .forEach { defaults.removeObject(forKey: $0) }
    }

    private static func loadWidgetSnapshots() -> [String: WidgetBoardSnapshot] {
        load([String: WidgetBoardSnapshot].self, key: Key.widgetSnapshots) ?? [:]
    }

    private static func normalizedSnapshot(_ snapshot: WidgetBoardSnapshot) -> WidgetBoardSnapshot {
        var snapshot = snapshot
        snapshot.stop = snapshot.stop.normalizedCoordinateOrder
        snapshot.departures = snapshot.departures.map { departure in
            var departure = departure
            departure.stop = departure.stop.normalizedCoordinateOrder
            departure.route = departure.route.map { routeStop in
                var routeStop = routeStop
                if let coordinate = routeStop.coordinate {
                    routeStop.coordinate = TransitCoordinate.normalized(
                        first: coordinate.latitude,
                        second: coordinate.longitude,
                        preferFirstAsLatitude: true
                    )
                }
                return routeStop
            }
            return departure
        }
        return snapshot
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, key: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
