import Foundation

enum SharedStore {
    static let appGroup = "group.eu.rjuhas.abfahrt"

    private enum Key {
        static let settings = "settings.v1"
        static let favorites = "favorites.v1"
        static let recentStops = "recentStops.v1"
        static let pinnedStopID = "pinnedStopID.v1"
        static let widgetSnapshot = "widgetSnapshot.v1"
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
        load([TransitStop].self, key: Key.favorites) ?? []
    }

    static func saveFavorites(_ stops: [TransitStop]) {
        save(stops, key: Key.favorites)
    }

    static func loadRecentStops() -> [TransitStop] {
        load([TransitStop].self, key: Key.recentStops) ?? []
    }

    static func saveRecentStops(_ stops: [TransitStop]) {
        save(stops, key: Key.recentStops)
    }

    static var pinnedStopID: String? {
        get { defaults.string(forKey: Key.pinnedStopID) }
        set { defaults.set(newValue, forKey: Key.pinnedStopID) }
    }

    static func loadWidgetSnapshot() -> WidgetBoardSnapshot? {
        load(WidgetBoardSnapshot.self, key: Key.widgetSnapshot)
    }

    static func saveWidgetSnapshot(_ snapshot: WidgetBoardSnapshot) {
        save(snapshot, key: Key.widgetSnapshot)
    }

    static func loadReminders() -> [DepartureReminder] {
        load([DepartureReminder].self, key: Key.reminders) ?? []
    }

    static func saveReminders(_ reminders: [DepartureReminder]) {
        save(reminders, key: Key.reminders)
    }

    static func resetUserData() {
        [Key.settings, Key.favorites, Key.recentStops, Key.pinnedStopID, Key.widgetSnapshot, Key.reminders]
            .forEach { defaults.removeObject(forKey: $0) }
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

