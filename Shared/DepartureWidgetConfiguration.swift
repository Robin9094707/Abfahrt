import AppIntents
import Foundation

struct WidgetStopEntity: AppEntity, Hashable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Haltestelle")
    static var defaultQuery = WidgetStopEntityQuery()

    let id: String
    let name: String
    let locality: String?
    let latitude: Double?
    let longitude: Double?

    var displayRepresentation: DisplayRepresentation {
        if let locality, !locality.isEmpty {
            return DisplayRepresentation(title: "\(name)", subtitle: "\(locality)")
        }
        return DisplayRepresentation(title: "\(name)")
    }

    init(stop: TransitStop) {
        id = stop.id
        name = stop.name
        locality = stop.locality
        latitude = stop.coordinate?.latitude
        longitude = stop.coordinate?.longitude
    }

    var transitStop: TransitStop {
        TransitStop(
            id: id,
            name: name,
            locality: locality,
            coordinate: latitude.flatMap { latitude in
                longitude.map { TransitCoordinate(latitude: latitude, longitude: $0) }
            }
        )
    }
}

struct WidgetStopEntityQuery: EntityStringQuery {
    func entities(for identifiers: [WidgetStopEntity.ID]) async throws -> [WidgetStopEntity] {
        let local = localStops()
        var result: [WidgetStopEntity] = []
        let client = EFAClient(baseURL: SharedStore.loadSettings().apiBaseURL)

        for identifier in identifiers {
            if let stop = local.first(where: { $0.id == identifier }) {
                result.append(WidgetStopEntity(stop: stop))
                continue
            }
            if let candidates = try? await client.searchStops(query: identifier, limit: 4),
               let stop = candidates.first(where: { $0.id == identifier }) {
                result.append(WidgetStopEntity(stop: stop))
            }
        }
        return result
    }

    func entities(matching string: String) async throws -> [WidgetStopEntity] {
        try await EFAClient(baseURL: SharedStore.loadSettings().apiBaseURL)
            .searchStops(query: string, limit: 30)
            .map(WidgetStopEntity.init(stop:))
    }

    func suggestedEntities() async throws -> [WidgetStopEntity] {
        unique(localStops()).prefix(30).map(WidgetStopEntity.init(stop:))
    }

    private func localStops() -> [TransitStop] {
        var stops = SharedStore.loadFavorites() + SharedStore.loadRecentStops()
        if let snapshot = SharedStore.loadWidgetSnapshot() { stops.insert(snapshot.stop, at: 0) }
        return unique(stops)
    }

    private func unique(_ stops: [TransitStop]) -> [TransitStop] {
        var seen = Set<String>()
        return stops.filter { seen.insert($0.id).inserted }
    }
}

struct WidgetLineEntity: AppEntity, Hashable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Linie")
    static var defaultQuery = WidgetLineEntityQuery()

    let id: String
    let number: String
    let name: String
    let mode: TransitMode

    var displayRepresentation: DisplayRepresentation {
        let subtitle = name.localizedCaseInsensitiveCompare(number) == .orderedSame ? mode.title : name
        return DisplayRepresentation(title: "\(number)", subtitle: "\(subtitle)")
    }

    init(line: TransitLine) {
        id = line.number
        number = line.number
        name = line.name
        mode = line.mode
    }

    init(departure: Departure) {
        id = departure.line
        number = departure.line
        name = departure.lineName ?? departure.mode.title
        mode = departure.mode
    }
}

struct WidgetLineEntityQuery: EntityStringQuery {
    func entities(for identifiers: [WidgetLineEntity.ID]) async throws -> [WidgetLineEntity] {
        var result: [WidgetLineEntity] = []
        let cached = suggestedLines()
        let client = EFAClient(baseURL: SharedStore.loadSettings().apiBaseURL)

        for identifier in identifiers {
            if let line = cached.first(where: { sameLine($0.number, identifier) }) {
                result.append(line)
                continue
            }
            if let candidates = try? await client.searchLines(query: identifier, limit: 10),
               let line = candidates.first(where: { sameLine($0.number, identifier) }) {
                result.append(WidgetLineEntity(line: line))
            }
        }
        return result
    }

    func entities(matching string: String) async throws -> [WidgetLineEntity] {
        let lines = try await EFAClient(baseURL: SharedStore.loadSettings().apiBaseURL)
            .searchLines(query: string, limit: 30)
            .map(WidgetLineEntity.init(line:))
        return unique(lines)
    }

    func suggestedEntities() async throws -> [WidgetLineEntity] {
        suggestedLines()
    }

    private func suggestedLines() -> [WidgetLineEntity] {
        let lines = SharedStore.loadWidgetSnapshot()?.departures.map(WidgetLineEntity.init(departure:)) ?? []
        return unique(lines)
    }

    private func unique(_ lines: [WidgetLineEntity]) -> [WidgetLineEntity] {
        var seen = Set<String>()
        return lines.filter { seen.insert(canonical($0.number)).inserted }
    }

    private func sameLine(_ lhs: String, _ rhs: String) -> Bool {
        canonical(lhs) == canonical(rhs)
    }

    private func canonical(_ value: String) -> String {
        value.filter { !$0.isWhitespace && $0 != "-" }.lowercased()
    }
}

struct WidgetLineOptionsProvider: DynamicOptionsProvider {
    @IntentParameterDependency<DepartureWidgetConfigurationIntent>(\.$stop)
    var intent

    func results() async throws -> [WidgetLineEntity] {
        guard let stop = intent?.stop?.transitStop else {
            return try await WidgetLineEntityQuery().suggestedEntities()
        }
        let departures = try await EFAClient(baseURL: SharedStore.loadSettings().apiBaseURL)
            .departures(for: stop, limit: 60)
        var seen = Set<String>()
        return departures
            .map(WidgetLineEntity.init(departure:))
            .filter { entity in
                let canonical = entity.number.filter { !$0.isWhitespace && $0 != "-" }.lowercased()
                return seen.insert(canonical).inserted
            }
    }
}

struct DepartureWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Live-Abfahrten"
    static var description = IntentDescription(
        "Wähle eine VRR-Haltestelle und optional eine Linie direkt in den Widget-Einstellungen."
    )

    @Parameter(title: "Haltestelle")
    var stop: WidgetStopEntity?

    @Parameter(title: "Linie (optional)", optionsProvider: WidgetLineOptionsProvider())
    var line: WidgetLineEntity?

    init() {}

    init(stop: WidgetStopEntity?, line: WidgetLineEntity? = nil) {
        self.stop = stop
        self.line = line
    }
}
