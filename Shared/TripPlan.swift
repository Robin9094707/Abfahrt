import Foundation

// MARK: - Orte

/// Start oder Ziel einer Route: Haltestelle, Adresse, Ort von Apple Karten oder der eigene Standort.
struct Place: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case currentLocation
        case stop
        case address
        case poi
    }

    var id: String
    var kind: Kind
    var name: String
    var subtitle: String?
    var coordinate: GeoPoint?

    static let currentLocation = Place(id: "current", kind: .currentLocation, name: "Mein Standort")

    static func stop(_ stop: Stop) -> Place {
        Place(id: stop.id, kind: .stop, name: stop.name, subtitle: stop.subtitle, coordinate: stop.coordinate)
    }

    static func coordinate(_ point: GeoPoint, name: String, subtitle: String? = nil, kind: Kind = .address) -> Place {
        Place(
            id: String(format: "coord:%.5f,%.5f", point.latitude, point.longitude),
            kind: kind,
            name: name,
            subtitle: subtitle,
            coordinate: point
        )
    }

    var symbol: String {
        switch kind {
        case .currentLocation: "location.fill"
        case .stop: "signpost.right.fill"
        case .address: "house.fill"
        case .poi: "mappin.circle.fill"
        }
    }

    /// EFA-Parameter für `XML_TRIP_REQUEST2` (`origin` / `destination`).
    func requestParameters(_ role: String, currentLocation: GeoPoint?) -> [String: String]? {
        switch kind {
        case .stop:
            return ["type_\(role)": "any", "name_\(role)": id]
        case .currentLocation:
            guard let currentLocation else { return nil }
            return Self.coordinateParameters(role, currentLocation)
        case .address, .poi:
            guard let coordinate else { return nil }
            return Self.coordinateParameters(role, coordinate)
        }
    }

    private static func coordinateParameters(_ role: String, _ point: GeoPoint) -> [String: String] {
        [
            "type_\(role)": "coord",
            "name_\(role)": String(format: "%.6f:%.6f:WGS84[dd.ddddd]", point.longitude, point.latitude)
        ]
    }
}

/// Gespeicherter Lieblingsort (Zuhause, Arbeit …).
struct SavedPlace: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var label: String
    var symbol: String
    var place: Place

    static let suggestedSymbols = ["house.fill", "briefcase.fill", "graduationcap.fill", "heart.fill", "cart.fill", "dumbbell.fill", "star.fill", "mappin"]
}

// MARK: - Optionen

/// Verkehrsmittel, die man ein- und ausschalten kann.
enum ModeCategory: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case ice
    case intercity
    case regional
    case sBahn
    case uBahn
    case tram
    case bus
    case expressBus
    case onDemand
    case ferry

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ice: "ICE"
        case .intercity: "IC / EC / Fernzüge"
        case .regional: "RE / RB"
        case .sBahn: "S-Bahn"
        case .uBahn: "U-Bahn / Stadtbahn"
        case .tram: "Straßenbahn"
        case .bus: "Bus"
        case .expressBus: "Schnellbus (SB)"
        case .onDemand: "On-Demand / AST"
        case .ferry: "Fähre & Seilbahn"
        }
    }

    var symbol: String {
        switch self {
        case .ice: "train.side.front.car"
        case .intercity: "train.side.middle.car"
        case .regional: "train.side.rear.car"
        case .sBahn: "lightrail.fill"
        case .uBahn: "tram.tunnel.fill"
        case .tram: "tram.fill"
        case .bus: "bus.fill"
        case .expressBus: "bus.doubledecker.fill"
        case .onDemand: "car.side.fill"
        case .ferry: "ferry.fill"
        }
    }

    /// EFA-Produktklassen dieser Kategorie (für `exclMOT_x`). ICE/IC teilen sich Klassen und werden zusätzlich lokal gefiltert.
    var productClasses: [Int] {
        switch self {
        case .ice, .intercity: [14, 15, 16]
        case .regional: [0, 13]
        case .sBahn: [1]
        case .uBahn: [2, 3]
        case .tram: [4]
        case .bus: [5, 6, 11, 19]
        case .expressBus: [7]
        case .onDemand: [10]
        case .ferry: [8, 9]
        }
    }
}

struct TripOptions: Codable, Hashable, Sendable {
    enum RouteType: String, Codable, CaseIterable, Sendable {
        case fastest
        case fewestChanges
        case leastWalking

        var title: String {
            switch self {
            case .fastest: "Schnellste"
            case .fewestChanges: "Wenig Umstiege"
            case .leastWalking: "Wenig Fußweg"
            }
        }

        var efaValue: String {
            switch self {
            case .fastest: "LEASTTIME"
            case .fewestChanges: "LEASTINTERCHANGE"
            case .leastWalking: "LEASTWALKING"
            }
        }
    }

    enum WalkSpeed: String, Codable, CaseIterable, Sendable {
        case slow
        case normal
        case fast

        var title: String {
            switch self {
            case .slow: "Gemütlich"
            case .normal: "Normal"
            case .fast: "Zügig"
            }
        }
    }

    var excluded: Set<ModeCategory> = []
    var routeType: RouteType = .fastest
    var walkSpeed: WalkSpeed = .normal
    /// `nil` = beliebig viele Umstiege.
    var maxChanges: Int?
    /// Maximale Fußweg-Dauer zu/von Haltestellen in Minuten.
    var maxWalkMinutes: Int = 20

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TripOptions()
        excluded = try c.decodeIfPresent(Set<ModeCategory>.self, forKey: .excluded) ?? d.excluded
        routeType = try c.decodeIfPresent(RouteType.self, forKey: .routeType) ?? d.routeType
        walkSpeed = try c.decodeIfPresent(WalkSpeed.self, forKey: .walkSpeed) ?? d.walkSpeed
        maxChanges = try c.decodeIfPresent(Int.self, forKey: .maxChanges)
        maxWalkMinutes = try c.decodeIfPresent(Int.self, forKey: .maxWalkMinutes) ?? d.maxWalkMinutes
    }

    var isDefault: Bool { self == TripOptions() }

    /// EFA-Parameter für die Optionen.
    var requestParameters: [String: String] {
        var parameters: [String: String] = [
            "routeType": routeType.efaValue,
            "changeSpeed": walkSpeed.rawValue,
            "trITMOTvalue100": String(maxWalkMinutes),
            "trITArrMOTvalue100": String(maxWalkMinutes),
            "trITDepMOTvalue100": String(maxWalkMinutes)
        ]
        if let maxChanges { parameters["maxChanges"] = String(maxChanges) }
        var classes = Set<Int>()
        for category in excluded where category != .ice && category != .intercity {
            classes.formUnion(category.productClasses)
        }
        // Fernverkehr nur auf Server-Seite ausschließen, wenn ICE und IC beide aus sind.
        if excluded.contains(.ice), excluded.contains(.intercity) {
            classes.formUnion(ModeCategory.ice.productClasses)
        }
        if !classes.isEmpty {
            parameters["excludedMeans"] = "checkbox"
            for value in classes { parameters["exclMOT_\(value)"] = "1" }
        }
        return parameters
    }

    /// Lokaler Feinfilter (z. B. ICE aus, IC an).
    func allows(_ journey: Journey) -> Bool {
        for leg in journey.legs where !leg.isWalk {
            let isLongDistance = leg.mode == .longDistance
            if isLongDistance {
                let isICE = (leg.trainType ?? "").uppercased() == "ICE" || (leg.lineName ?? leg.line ?? "").uppercased().hasPrefix("ICE")
                if isICE, excluded.contains(.ice) { return false }
                if !isICE, excluded.contains(.intercity) { return false }
            }
        }
        if let maxChanges, journey.interchanges > maxChanges { return false }
        return true
    }
}

// MARK: - Verbindung

/// Haltepunkt am Anfang oder Ende eines Abschnitts.
struct TripPoint: Codable, Hashable, Sendable {
    var name: String
    var stopID: String?
    var numericStopID: String?
    var coordinate: GeoPoint?
    var platform: String?
    var plannedPlatform: String?
    var planned: Date?
    var estimated: Date?

    var time: Date? { estimated ?? planned }

    var delayMinutes: Int {
        guard let planned, let estimated else { return 0 }
        return Int((estimated.timeIntervalSince(planned) / 60).rounded())
    }

    var hasPlatformChange: Bool {
        guard let platform, let plannedPlatform else { return false }
        return platform != plannedPlatform
    }
}

/// Eine Fußweg-Anweisung („Links abbiegen auf Neudorfer Straße“).
struct WalkInstruction: Codable, Hashable, Sendable {
    var text: String
    var street: String?
    var turn: String
    var distance: Double
    var coordinate: GeoPoint?
    /// Index im Wegverlauf (`TripLeg.path`), an dem die Anweisung gilt.
    var pathIndex: Int?

    var symbol: String {
        switch turn {
        case "LEFT": "arrow.turn.up.left"
        case "RIGHT": "arrow.turn.up.right"
        case "SLIGHT_LEFT": "arrow.up.left"
        case "SLIGHT_RIGHT": "arrow.up.right"
        case "SHARP_LEFT": "arrow.uturn.left"
        case "SHARP_RIGHT": "arrow.uturn.right"
        case "DESTINATION": "mappin.circle.fill"
        default: "arrow.up"
        }
    }
}

/// Ein Abschnitt einer Verbindung: zu Fuß oder mit einem Verkehrsmittel.
struct TripLeg: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var isWalk: Bool
    var mode: TransitMode
    var line: String?
    var lineName: String?
    var lineID: String?
    var tripCode: String?
    var trainType: String?
    var direction: String?
    var operatorName: String?
    var origin: TripPoint
    var destination: TripPoint
    var stops: [JourneyStop]
    var path: [GeoPoint]
    var distance: Double?
    var duration: TimeInterval
    var instructions: [WalkInstruction]
    var isRealtime: Bool
    var isCancelled: Bool
    var messages: [ServiceMessage]
    var hints: [String]

    var departure: Date? { origin.time }
    var arrival: Date? { destination.time }

    /// Ab wann/bis wann der Abschnitt live dauert.
    var liveDuration: TimeInterval {
        guard let departure, let arrival else { return duration }
        return max(0, arrival.timeIntervalSince(departure))
    }

    /// „ICE 108“, „RE 1“, „923“.
    var displayLine: String {
        if isWalk { return "Fußweg" }
        if mode == .longDistance || mode == .regionalTrain, let trainType, let line, line.allSatisfy(\.isNumber) {
            return "\(trainType) \(line)"
        }
        return line ?? lineName ?? mode.title
    }

    /// Kurzform für Badges: „RE 1 (RRX)“ → „RE 1“.
    var badgeLine: String {
        let value = displayLine
        if let range = value.range(of: " (") { return String(value[..<range.lowerBound]) }
        return value
    }

    var walkMinutes: Int { max(1, Int((liveDuration / 60).rounded(.up))) }

    /// Abfahrt in dem Format, das die übrigen Ansichten kennen.
    var asDeparture: Departure? {
        guard !isWalk, let planned = origin.planned else { return nil }
        let stop = Stop(id: origin.stopID ?? origin.name, name: origin.name, coordinate: origin.coordinate)
        let id = [lineID ?? line ?? "?", tripCode ?? direction ?? "", String(Int(planned.timeIntervalSince1970))].joined(separator: "|")
        return Departure(
            id: id,
            stop: stop,
            platform: origin.platform.map { Platform(id: $0, label: $0, coordinate: origin.coordinate) },
            plannedPlatformLabel: origin.plannedPlatform,
            line: badgeLine,
            lineID: lineID,
            lineName: lineName,
            directionCode: lineID.flatMap(VRRParser.directionCode(fromLineID:)),
            destination: direction ?? destination.name,
            origin: nil,
            mode: mode,
            plannedTime: planned,
            estimatedTime: origin.estimated,
            isRealtime: isRealtime,
            isCancelled: isCancelled,
            messages: messages,
            tripCode: tripCode,
            numericStopID: origin.numericStopID,
            operatorName: operatorName,
            trainName: lineName
        )
    }
}

/// Umstieg zwischen zwei Verkehrsmitteln.
struct Transfer: Hashable, Sendable {
    var fromLeg: Int
    var toLeg: Int
    /// Verbleibende Zeit nach Fußweg (negativ = Anschluss weg).
    var bufferMinutes: Int
    var walkMinutes: Int
    var stopName: String

    var isBroken: Bool { bufferMinutes < 0 }
    var isTight: Bool { bufferMinutes < 2 }
}

/// Eine komplette Verbindung von A nach B.
struct Journey: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var legs: [TripLeg]
    var interchanges: Int

    var departure: Date? { legs.first?.departure }
    var arrival: Date? { legs.last?.arrival }
    var plannedArrival: Date? { legs.last?.destination.planned }

    var duration: TimeInterval {
        guard let departure, let arrival else { return legs.reduce(0) { $0 + $1.duration } }
        return arrival.timeIntervalSince(departure)
    }

    var transitLegs: [TripLeg] { legs.filter { !$0.isWalk } }
    var firstTransit: TripLeg? { transitLegs.first }
    var walkingDistance: Double { legs.filter(\.isWalk).compactMap(\.distance).reduce(0, +) }
    var walkingMinutes: Int { legs.filter(\.isWalk).reduce(0) { $0 + $1.walkMinutes } }
    var isCancelled: Bool { legs.contains(where: \.isCancelled) }
    var isRealtime: Bool { transitLegs.contains(where: \.isRealtime) }
    var arrivalDelay: Int { legs.last?.destination.delayMinutes ?? 0 }

    var originName: String { legs.first?.origin.name ?? "Start" }
    var destinationName: String { legs.last?.destination.name ?? "Ziel" }

    /// Alle Umstiege mit verbleibender Zeit (berücksichtigt Verspätungen und Fußwege dazwischen).
    var transfers: [Transfer] {
        var result: [Transfer] = []
        var previous: Int?
        var walk = 0
        for (index, leg) in legs.enumerated() {
            if leg.isWalk {
                walk += Int((leg.duration / 60).rounded())
                continue
            }
            if let previous, let arrival = legs[previous].arrival, let departure = leg.departure {
                let buffer = Int(floor(departure.timeIntervalSince(arrival) / 60)) - walk
                result.append(Transfer(fromLeg: previous, toLeg: index, bufferMinutes: buffer, walkMinutes: walk, stopName: legs[previous].destination.name))
            }
            previous = index
            walk = 0
        }
        return result
    }

    var hasBrokenConnection: Bool { isCancelled || transfers.contains(where: \.isBroken) }

    /// Stabile Kennung aus Linien und geplanten Zeiten.
    static func signature(_ legs: [TripLeg]) -> String {
        legs.map { leg in
            "\(leg.isWalk ? "walk" : (leg.lineID ?? leg.line ?? "?"))@\(Int(leg.origin.planned?.timeIntervalSince1970 ?? 0))"
        }.joined(separator: ">")
    }
}

/// Eine gestartete Navigation.
struct NavigationSession: Codable, Hashable, Sendable {
    var journey: Journey
    var origin: Place
    var destination: Place
    var options: TripOptions
    var startedAt: Date
    /// Abschnitt, auf dem man sich gerade befindet.
    var legIndex: Int
    /// Abschnitt, in den man eingestiegen ist (bestätigt per GPS oder manuell).
    var boardedLeg: Int?

    var isExpired: Bool {
        guard let arrival = journey.arrival else { return Date().timeIntervalSince(startedAt) > 12 * 3_600 }
        return Date() > arrival.addingTimeInterval(45 * 60)
    }
}

// MARK: - Parser

extension VRRParser {
    static func journeys(from data: Data) throws -> [Journey] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { throw VRRError.malformed }
        let items = (root["journeys"] as? [Any] ?? []).compactMap { $0 as? JSON }
        if items.isEmpty, let error = tripError(root) { throw VRRError.service(error) }
        var seen = Set<String>()
        return items.compactMap(parseJourney)
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.departure ?? .distantFuture) < ($1.departure ?? .distantFuture) }
    }

    private static func tripError(_ root: JSON) -> String? {
        let messages = (root["systemMessages"] as? [Any] ?? []).compactMap { $0 as? JSON }
        for message in messages where string(message["type"]) == "error" {
            let code = int(message["code"]) ?? 0
            switch code {
            case -8011, -8012: return "Start oder Ziel ist nicht eindeutig. Wähle einen Vorschlag aus der Liste."
            case -8010: return "Start oder Ziel wurde nicht gefunden."
            case -9999, -4000: return "Für diese Anfrage wurde keine Verbindung gefunden."
            default: continue
            }
        }
        return nil
    }

    static func parseJourney(_ json: JSON) -> Journey? {
        let rawLegs = (json["legs"] as? [Any] ?? []).compactMap { $0 as? JSON }
        var legs: [TripLeg] = []
        for (index, raw) in rawLegs.enumerated() {
            if let leg = parseLeg(raw, index: index) { legs.append(leg) }
        }
        guard !legs.isEmpty else { return nil }
        // Fußwege ohne Zeiten bekommen Zeiten von den Nachbarn.
        for index in legs.indices where legs[index].isWalk {
            if legs[index].origin.planned == nil, index > 0 {
                legs[index].origin.planned = legs[index - 1].destination.planned
                legs[index].origin.estimated = legs[index - 1].destination.estimated
            }
            if legs[index].destination.planned == nil, let start = legs[index].origin.planned {
                legs[index].destination.planned = start.addingTimeInterval(legs[index].duration)
                legs[index].destination.estimated = legs[index].origin.estimated?.addingTimeInterval(legs[index].duration)
            }
        }
        return Journey(id: Journey.signature(legs), legs: legs, interchanges: int(json["interchanges"]) ?? max(0, legs.filter { !$0.isWalk }.count - 1))
    }

    static func parseLeg(_ json: JSON, index: Int) -> TripLeg? {
        guard let originJSON = json["origin"] as? JSON, let destinationJSON = json["destination"] as? JSON else { return nil }
        let transportation = json["transportation"] as? JSON ?? [:]
        let product = transportation["product"] as? JSON ?? [:]
        let productClass = int(product["class"])
        let properties = transportation["properties"] as? JSON ?? [:]
        let productName = string(product["name"]) ?? ""
        let isWalk = productClass == 99 || productClass == 100 || productName.lowercased().contains("footpath")
            || productName.lowercased().contains("fußweg")

        let number = string(transportation["number"]) ?? string(transportation["disassembledName"])
        let name = string(transportation["name"])
        let mode = isWalk ? .other : transitMode(productClass: productClass, number: number ?? name ?? "", productName: productName)

        let realtimeStatus = stringArray(json["realtimeStatus"])
        let cancelled = bool(json["isCancelled"])
            || realtimeStatus.contains { $0.localizedCaseInsensitiveContains("CANCEL") }
            || bool(originJSON["isCancelled"])

        let stopsRaw = json["stopSequence"] as? [Any] ?? []
        let path = (json["coords"] as? [Any] ?? []).compactMap { coordinate($0) }

        let instructions = walkInstructions(json["pathDescriptions"] as? [Any] ?? [])

        var messages = (json["infos"] as? [Any] ?? []).compactMap { value -> ServiceMessage? in
            guard let info = value as? JSON else { return nil }
            let link = (info["infoLinks"] as? [Any])?.first as? JSON
            let title = string(link?["subtitle"]) ?? string(link?["title"]) ?? string(info["title"]) ?? string(link?["urlText"])
            guard let title, !title.isEmpty else { return nil }
            let priority = string(info["priority"])
            return ServiceMessage(
                id: string(info["id"]) ?? title,
                title: stripHTML(title),
                detail: string(link?["content"]).map(stripHTML),
                isWarning: priority == "high" || priority == "veryHigh",
                kind: string(info["type"]),
                priority: priority,
                url: string(link?["url"])
            )
        }
        var seen = Set<String>()
        messages = messages.filter { seen.insert($0.id).inserted }

        let hints = (json["hints"] as? [Any] ?? []).compactMap { ($0 as? JSON).flatMap { string($0["content"]) } }

        let origin = tripPoint(originJSON, departure: true)
        let destination = tripPoint(destinationJSON, departure: false)
        var duration = double(json["duration"]) ?? 0
        if duration == 0, let start = origin.planned, let end = destination.planned { duration = end.timeIntervalSince(start) }

        return TripLeg(
            id: "\(index)",
            isWalk: isWalk,
            mode: mode,
            line: isWalk ? nil : (number ?? name),
            lineName: isWalk ? nil : name,
            lineID: string(transportation["id"]),
            tripCode: string(properties["tripCode"]),
            trainType: string(properties["trainType"]),
            direction: string((transportation["destination"] as? JSON)?["name"]),
            operatorName: string((transportation["operator"] as? JSON)?["name"]),
            origin: origin,
            destination: destination,
            stops: journeyStops(from: stopsRaw),
            path: path,
            distance: double(json["distance"]) ?? (isWalk ? pathLength(path) : nil),
            duration: duration,
            instructions: instructions,
            isRealtime: bool(json["isRealtimeControlled"]) || origin.estimated != nil && !isWalk,
            isCancelled: cancelled,
            messages: messages,
            hints: hints
        )
    }

    /// Fußweg-Anweisungen des VRR, bereinigt: keine „Einstieg Bus …“-Pseudostraßen,
    /// keine Mini-Schritte ohne Richtungswechsel, Position über den Index im Wegverlauf.
    static func walkInstructions(_ raw: [Any]) -> [WalkInstruction] {
        var result: [WalkInstruction] = []
        for (offset, value) in raw.enumerated() {
            guard let item = value as? JSON else { continue }
            let turn = string(item["turnDirection"]) ?? "STRAIGHT"
            let manoeuvre = (string(item["manoeuvre"]) ?? "").uppercased()
            var street = string(item["name"]).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            if let name = street?.lowercased(),
               name.hasPrefix("einstieg") || name.hasPrefix("ausstieg") || name.hasPrefix("umstieg") || name.hasPrefix("ziel") {
                street = nil
            }
            // Ein-/Ausstieg ist das Ende des Fußwegs, keine eigene Anweisung.
            if manoeuvre == "ENTER" || manoeuvre == "LEAVE" || manoeuvre == "DESTINATION" { continue }
            let distance = double(item["distance"]) ?? 0
            let isStraight = turn == "STRAIGHT" || turn == "UNKNOWN"
            let isSpecial = (street ?? "").lowercased().contains("ampel") || (street ?? "").lowercased().contains("treppe")
                || (street ?? "").lowercased().contains("aufzug")
            // Geradeaus ohne neue Straße nach dem Start bringt nichts.
            if offset > 0, isStraight, street == nil, !isSpecial { continue }
            let text = offset == 0 && isStraight && !isSpecial
                ? (street.map { "Losgehen auf \($0)" } ?? "Losgehen")
                : walkText(turn: turn, manoeuvre: manoeuvre, street: street)
            result.append(WalkInstruction(
                text: text,
                street: street,
                turn: turn == "UNKNOWN" ? "STRAIGHT" : turn,
                distance: distance,
                coordinate: coordinate(item["coord"]),
                pathIndex: int(item["fromCoordsIndex"])
            ))
        }
        return result
    }

    private static func pathLength(_ path: [GeoPoint]) -> Double? {
        guard path.count >= 2 else { return nil }
        return zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    static func tripPoint(_ json: JSON, departure: Bool) -> TripPoint {
        let parent = json["parent"] as? JSON
        let isPlatform = string(json["type"]) == "platform"
        let stopJSON = isPlatform ? (parent ?? json) : json
        let properties = json["properties"] as? JSON ?? [:]
        var name = string(stopJSON["name"]) ?? string(json["name"]) ?? "Halt"
        if string(json["type"]) != "stop", !isPlatform, let full = string(json["name"]) { name = full }
        let platform = (string(properties["platformName"]) ?? string(properties["platform"])
            ?? (isPlatform ? string(json["disassembledName"]) : nil)).map(shortPlatform)
        let numeric = string(properties["stopId"]) ?? string((stopJSON["properties"] as? JSON)?["stopId"])
        let type = string(stopJSON["type"])
        return TripPoint(
            name: name,
            stopID: type == "stop" ? string(stopJSON["id"]) : nil,
            numericStopID: numeric,
            coordinate: coordinate(json["coord"]) ?? coordinate(stopJSON["coord"]),
            platform: platform.flatMap { $0.isEmpty || $0 == "0" ? nil : cleanPlatform($0) },
            plannedPlatform: string(properties["plannedPlatformName"]).map(shortPlatform).map(cleanPlatform),
            planned: date(json[departure ? "departureTimePlanned" : "arrivalTimePlanned"])
                ?? date(json[departure ? "arrivalTimePlanned" : "departureTimePlanned"]),
            estimated: date(json[departure ? "departureTimeEstimated" : "arrivalTimeEstimated"])
        )
    }

    /// „U-Bahn Gleis 2“ → „2“, „Bstg. 3“ → „3“.
    static func shortPlatform(_ value: String) -> String {
        for marker in ["Gleis ", "Bstg. ", "Bussteig ", "Steig "] {
            if let range = value.range(of: marker, options: .backwards) {
                let rest = value[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest }
            }
        }
        return value
    }

    static func walkText(turn: String, manoeuvre: String, street rawStreet: String?) -> String {
        var street = rawStreet
        if let value = street?.lowercased() {
            if value.contains("ampel") { return "Über die Ampel gehen" }
            if value.contains("rolltreppe") { return "Die Rolltreppe nehmen" }
            if value.contains("treppe") { return "Die Treppe nehmen" }
            if value.contains("aufzug") { return "Den Aufzug nehmen" }
            if value == "fußweg" || value == "weg" || value.isEmpty { street = nil }
        }
        let target = street.map { " auf \($0)" } ?? ""
        switch manoeuvre {
        case "ORIGIN": return "Losgehen" + (street.map { " auf \($0)" } ?? "")
        case "DESTINATION": return "Ziel erreicht"
        default: break
        }
        switch turn {
        case "LEFT": return "Links abbiegen" + target
        case "RIGHT": return "Rechts abbiegen" + target
        case "SLIGHT_LEFT": return "Leicht links halten" + target
        case "SLIGHT_RIGHT": return "Leicht rechts halten" + target
        case "SHARP_LEFT": return "Scharf links abbiegen" + target
        case "SHARP_RIGHT": return "Scharf rechts abbiegen" + target
        case "U_TURN": return "Umdrehen"
        default: return street.map { "Weiter auf \($0)" } ?? "Geradeaus weiter"
        }
    }
}

// MARK: - Client

extension VRRClient {
    /// Verbindungen von A nach B inkl. Echtzeit.
    func trips(
        from origin: Place,
        to destination: Place,
        currentLocation: GeoPoint?,
        at date: Date? = nil,
        arriveBy: Bool = false,
        options: TripOptions = TripOptions(),
        count: Int = 6
    ) async throws -> [Journey] {
        guard let originParameters = origin.requestParameters("origin", currentLocation: currentLocation),
              let destinationParameters = destination.requestParameters("destination", currentLocation: currentLocation) else {
            throw VRRError.service("Dein Standort ist noch nicht bekannt.")
        }
        var parameters: [String: String] = [
            "version": Self.interfaceVersion,
            "useRealtime": "1",
            "calcNumberOfTrips": String(count),
            "locationServerActive": "1",
            "useProxFootSearch": "1",
            "itdTripDateTimeDepArr": arriveBy ? "arr" : "dep"
        ]
        parameters.merge(originParameters) { $1 }
        parameters.merge(destinationParameters) { $1 }
        parameters.merge(options.requestParameters) { $1 }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        formatter.dateFormat = "yyyyMMdd"
        let when = date ?? Date()
        parameters["itdDate"] = formatter.string(from: when)
        formatter.dateFormat = "HHmm"
        parameters["itdTime"] = formatter.string(from: when)

        // Nur ICE oder nur IC aus: Der VRR kann das nicht unterscheiden. Deshalb zusätzlich
        // ohne Fernverkehr anfragen und die Ergebnisse zusammenführen.
        let splitLongDistance = options.excluded.contains(.ice) != options.excluded.contains(.intercity)
        if splitLongDistance {
            var noLongDistance = parameters
            noLongDistance["excludedMeans"] = "checkbox"
            for value in ModeCategory.ice.productClasses { noLongDistance["exclMOT_\(value)"] = "1" }
            let mixedParameters = parameters
            let regionalParameters = noLongDistance
            async let mixed = requestData("XML_TRIP_REQUEST2", mixedParameters, timeout: 30)
            async let regional = requestData("XML_TRIP_REQUEST2", regionalParameters, timeout: 30)
            let first = (try? VRRParser.journeys(from: try await mixed)) ?? []
            let second = try VRRParser.journeys(from: try await regional)
            var seen = Set<String>()
            return (first + second)
                .filter(options.allows)
                .filter { seen.insert($0.id).inserted }
                .sorted { ($0.departure ?? .distantFuture) < ($1.departure ?? .distantFuture) }
        }

        let data = try await requestData("XML_TRIP_REQUEST2", parameters, timeout: 30)
        return try VRRParser.journeys(from: data).filter(options.allows)
    }

    /// Haltestellen, Adressen und wichtige Orte aus dem VRR-Verzeichnis.
    func searchPlaces(_ query: String, limit: Int = 15) async throws -> [Place] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return [] }
        let data = try await requestData("XML_STOPFINDER_REQUEST", [
            "type_sf": "any",
            "name_sf": clean,
            "anyMaxSizeHitList": String(limit),
            "anyObjFilter_sf": "0"
        ])
        return VRRParser.places(from: data, limit: limit)
    }
}

extension VRRParser {
    static func places(from data: Data, limit: Int) -> [Place] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { return [] }
        let locations = (root["locations"] as? [Any] ?? []).compactMap { $0 as? JSON }
            .sorted { (int($0["matchQuality"]) ?? 0) > (int($1["matchQuality"]) ?? 0) }
        var result: [Place] = []
        for location in locations {
            let type = string(location["type"]) ?? ""
            let locality = string((location["parent"] as? JSON)?["name"])
            let point = coordinate(location["coord"])
            switch type {
            case "stop":
                if let stop = parseStop(location) { result.append(.stop(stop)) }
            case "street", "singlehouse", "address", "poi":
                guard let point else { continue }
                var name = string(location["disassembledName"]) ?? string(location["name"]) ?? "Ort"
                if let locality, name.hasPrefix(locality + ", ") { name = String(name.dropFirst(locality.count + 2)) }
                result.append(.coordinate(point, name: name, subtitle: locality, kind: type == "poi" ? .poi : .address))
            default:
                continue
            }
            if result.count >= limit { break }
        }
        return result
    }
}
