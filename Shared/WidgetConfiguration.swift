import AppIntents
import Foundation

struct WidgetStopEntity: AppEntity, Hashable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Haltestelle")
    static var defaultQuery = WidgetStopQuery()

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

    init(stop: Stop) {
        id = stop.id
        name = stop.name
        locality = stop.locality
        latitude = stop.coordinate?.latitude
        longitude = stop.coordinate?.longitude
    }

    var stop: Stop {
        var coordinate: GeoPoint?
        if let latitude, let longitude { coordinate = GeoPoint(latitude: latitude, longitude: longitude) }
        return Stop(id: id, name: name, locality: locality, coordinate: coordinate)
    }
}

struct WidgetStopQuery: EntityStringQuery {
    func entities(for identifiers: [WidgetStopEntity.ID]) async throws -> [WidgetStopEntity] {
        let known = SharedStore.suggestedStops
        var result: [WidgetStopEntity] = []
        for identifier in identifiers {
            if let stop = known.first(where: { $0.id == identifier }) ?? SharedStore.snapshot(for: identifier)?.stop {
                result.append(WidgetStopEntity(stop: stop))
            } else if let stop = try? await VRRClient().searchStops(identifier, limit: 5).first(where: { $0.id == identifier }) {
                result.append(WidgetStopEntity(stop: stop))
            }
        }
        return result
    }

    func entities(matching string: String) async throws -> [WidgetStopEntity] {
        try await VRRClient().searchStops(string, limit: 30).map(WidgetStopEntity.init(stop:))
    }

    func suggestedEntities() async throws -> [WidgetStopEntity] {
        SharedStore.suggestedStops.prefix(30).map(WidgetStopEntity.init(stop:))
    }
}

struct WidgetLineEntity: AppEntity, Hashable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Linie")
    static var defaultQuery = WidgetLineQuery()

    /// `Linie|Richtung`, z. B. `923|R` oder nur `923`.
    let id: String
    let line: String
    let destination: String?

    var displayRepresentation: DisplayRepresentation {
        if let destination {
            return DisplayRepresentation(title: "\(line)", subtitle: "Richtung \(destination)")
        }
        return DisplayRepresentation(title: "\(line)", subtitle: "Beide Richtungen")
    }

    init(id: String, line: String, destination: String?) {
        self.id = id
        self.line = line
        self.destination = destination
    }

    init(departure: Departure) {
        line = departure.line
        destination = departure.destination
        id = "\(departure.line)|\(departure.directionCode ?? departure.destination)"
    }

    var directionKey: String? {
        let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
        return parts.count == 2 ? parts[1] : nil
    }

    func matches(_ departure: Departure) -> Bool {
        guard departure.canonicalLine == Departure.canonical(line) else { return false }
        guard let key = directionKey else { return true }
        return departure.directionCode == key || departure.destination == key
            || (departure.directionCode == nil && departure.destination == destination)
    }
}

struct WidgetLineQuery: EntityQuery {
    func entities(for identifiers: [WidgetLineEntity.ID]) async throws -> [WidgetLineEntity] {
        identifiers.map { identifier in
            let parts = identifier.split(separator: "|", maxSplits: 1).map(String.init)
            let favorite = SharedStore.favoriteLines.first {
                Departure.canonical($0.line) == Departure.canonical(parts.first ?? "")
                    && ($0.directionCode ?? $0.destination) == parts.last
            }
            return WidgetLineEntity(
                id: identifier,
                line: parts.first ?? identifier,
                destination: parts.count == 2 ? (favorite?.destination ?? parts[1]) : nil
            )
        }
    }

    func suggestedEntities() async throws -> [WidgetLineEntity] {
        favoriteEntities()
    }

    func favoriteEntities() -> [WidgetLineEntity] {
        SharedStore.favoriteLines.map {
            WidgetLineEntity(id: "\($0.line)|\($0.directionCode ?? $0.destination)", line: $0.line, destination: $0.destination)
        }
    }
}

struct WidgetLineOptionsProvider: DynamicOptionsProvider {
    @IntentParameterDependency<DepartureWidgetIntent>(\.$stop)
    var intent

    func results() async throws -> [WidgetLineEntity] {
        guard let stop = intent?.stop.stop else { return WidgetLineQuery().favoriteEntities() }
        let departures = try await VRRClient().departures(for: stop, limit: 80)
        var seen = Set<String>()
        var result: [WidgetLineEntity] = []
        for departure in departures {
            let entity = WidgetLineEntity(departure: departure)
            if seen.insert(entity.id).inserted { result.append(entity) }
        }
        return result.sorted {
            $0.line.localizedStandardCompare($1.line) == .orderedAscending
        }
    }
}

struct DepartureWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Abfahrten"
    static var description = IntentDescription("Wähle eine Haltestelle und optional eine Linie in einer Richtung.")

    @Parameter(title: "Haltestelle")
    var stop: WidgetStopEntity?

    @Parameter(title: "Linie & Richtung (optional)", optionsProvider: WidgetLineOptionsProvider())
    var line: WidgetLineEntity?

    init() {}

    init(stop: WidgetStopEntity?, line: WidgetLineEntity? = nil) {
        self.stop = stop
        self.line = line
    }
}
