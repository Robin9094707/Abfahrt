import Foundation

/// Lokaler Speicher in der App Group (für App und Widgets).
/// Abfahrt 3 verwendet eigene Schlüssel und übernimmt bewusst keine alten Daten.
enum SharedStore {
    static let appGroup = "group.eu.rjuhas.abfahrt"

    private enum Key {
        static let settings = "v3.settings"
        static let favoriteLines = "v3.favoriteLines"
        static let favoriteStops = "v3.favoriteStops"
        static let recentStops = "v3.recentStops"
        static let nearbyStops = "v3.nearbyStops"
        static let checkIn = "v3.checkIn"
        static let alarms = "v3.alarms"
        static let snapshots = "v3.snapshots"

        static let savedPlaces = "v3.savedPlaces"
        static let recentPlaces = "v3.recentPlaces"
        static let tripOptions = "v3.tripOptions"
        static let navigation = "v3.navigation"
        static let all = [settings, favoriteLines, favoriteStops, recentStops, nearbyStops, checkIn, alarms, snapshots, "v3.reminders",
                          savedPlaces, recentPlaces, tripOptions, navigation]
        static let legacy = [
            "settings.v1", "favorites.v1", "recentStops.v1", "pinnedStopID.v1",
            "widgetSnapshot.v1", "widgetSnapshots.v2", "reminders.v1"
        ]
    }

    static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroup) ?? .standard
    }

    /// Entfernt Daten älterer App-Versionen (keine Migration).
    static func removeLegacyData() {
        Key.legacy.forEach { defaults.removeObject(forKey: $0) }
    }

    static var settings: AppSettings {
        get { load(AppSettings.self, Key.settings) ?? .standard }
        set { save(newValue, Key.settings) }
    }

    static var favoriteLines: [FavoriteLine] {
        get { load([FavoriteLine].self, Key.favoriteLines) ?? [] }
        set { save(newValue, Key.favoriteLines) }
    }

    static var favoriteStops: [Stop] {
        get { load([Stop].self, Key.favoriteStops) ?? [] }
        set { save(newValue, Key.favoriteStops) }
    }

    static var recentStops: [Stop] {
        get { load([Stop].self, Key.recentStops) ?? [] }
        set { save(newValue, Key.recentStops) }
    }

    static var nearbyStops: [Stop] {
        get { load([Stop].self, Key.nearbyStops) ?? [] }
        set { save(newValue, Key.nearbyStops) }
    }

    static var checkIn: CheckIn? {
        get { load(CheckIn.self, Key.checkIn) }
        set {
            if let newValue { save(newValue, Key.checkIn) } else { defaults.removeObject(forKey: Key.checkIn) }
        }
    }

    static var alarms: [SmartAlarm] {
        get { load([SmartAlarm].self, Key.alarms) ?? [] }
        set { save(newValue, Key.alarms) }
    }

    static var savedPlaces: [SavedPlace] {
        get { load([SavedPlace].self, Key.savedPlaces) ?? [] }
        set { save(newValue, Key.savedPlaces) }
    }

    static var recentPlaces: [Place] {
        get { load([Place].self, Key.recentPlaces) ?? [] }
        set { save(newValue, Key.recentPlaces) }
    }

    static var tripOptions: TripOptions {
        get { load(TripOptions.self, Key.tripOptions) ?? TripOptions() }
        set { save(newValue, Key.tripOptions) }
    }

    /// Laufende Navigation (Verbindung + Ziel), damit sie einen Neustart überlebt.
    static var navigation: NavigationSession? {
        get { load(NavigationSession.self, Key.navigation) }
        set {
            if let newValue { save(newValue, Key.navigation) } else { defaults.removeObject(forKey: Key.navigation) }
        }
    }

    static func snapshot(for stopID: String) -> BoardSnapshot? {
        snapshots[stopID]
    }

    static func saveSnapshot(_ snapshot: BoardSnapshot) {
        var all = snapshots
        all[snapshot.stop.id] = snapshot
        if all.count > 16 {
            let keep = all.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(16)
            all = Dictionary(uniqueKeysWithValues: keep.map { ($0.stop.id, $0) })
        }
        save(all, Key.snapshots)
    }

    /// Haltestellen, die als Widget-Vorschläge angeboten werden.
    static var suggestedStops: [Stop] {
        var seen = Set<String>()
        let lineStops = favoriteLines.map(\.stop)
        let candidates: [Stop] = favoriteStops + lineStops + Array(nearbyStops.prefix(6)) + recentStops
        return candidates
            .filter { seen.insert($0.id).inserted }
    }

    static func resetAll() {
        (Key.all + Key.legacy).forEach { defaults.removeObject(forKey: $0) }
    }

    private static var snapshots: [String: BoardSnapshot] {
        load([String: BoardSnapshot].self, Key.snapshots) ?? [:]
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
