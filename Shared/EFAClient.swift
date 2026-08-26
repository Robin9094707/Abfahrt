import Foundation

struct EFAClient: Sendable {
    static let officialTestBaseURL = "https://openservice-test.vrr.de/openservice"
    static let communityFallbackBaseURL = "https://efa.vrr.de/vrr"
    static let interfaceVersion = "10.4.18.18"

    var baseURL: String
    var timeout: TimeInterval = 18

    init(baseURL: String = EFAClient.officialTestBaseURL) {
        self.baseURL = baseURL
    }

    func searchStops(query: String, limit: Int = 25) async throws -> [TransitStop] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return [] }

        let data = try await request(
            endpoint: "XML_STOPFINDER_REQUEST",
            queryItems: [
                .init(name: "outputFormat", value: "rapidJSON"),
                .init(name: "language", value: "de"),
                .init(name: "type_sf", value: "any"),
                .init(name: "name_sf", value: clean),
                .init(name: "anyMaxSizeHitList", value: String(limit)),
                .init(name: "coordOutputFormat", value: "WGS84[dd.ddddd]")
            ]
        )
        return try EFAParser.stops(from: data, limit: limit)
    }

    func nearbyStops(
        latitude: Double,
        longitude: Double,
        radius: Double,
        limit: Int = 50
    ) async throws -> [TransitStop] {
        let coordinate = "\(longitude):\(latitude):WGS84[dd.ddddd]"
        let data = try await request(
            endpoint: "XML_COORD_REQUEST",
            queryItems: [
                .init(name: "outputFormat", value: "rapidJSON"),
                .init(name: "language", value: "de"),
                .init(name: "coord", value: coordinate),
                .init(name: "coordOutputFormat", value: "WGS84[dd.ddddd]"),
                .init(name: "inclFilter", value: "1"),
                .init(name: "type_1", value: "STOP"),
                .init(name: "radius_1", value: String(Int(radius))),
                .init(name: "max", value: String(limit))
            ]
        )
        return try EFAParser.stops(
            from: data,
            origin: TransitCoordinate(latitude: latitude, longitude: longitude),
            limit: limit
        )
    }

    func departures(for stop: TransitStop, limit: Int = 40) async throws -> [Departure] {
        let data = try await request(
            endpoint: "XML_DM_REQUEST",
            queryItems: [
                .init(name: "outputFormat", value: "rapidJSON"),
                .init(name: "version", value: Self.interfaceVersion),
                .init(name: "language", value: "de"),
                .init(name: "type_dm", value: "stop"),
                .init(name: "name_dm", value: stop.id),
                .init(name: "mode", value: "direct"),
                .init(name: "useProxFootSearch", value: "0"),
                .init(name: "useRealtime", value: "1"),
                .init(name: "includeCompleteStopSeq", value: "1"),
                .init(name: "coordOutputFormat", value: "WGS84[dd.ddddd]"),
                .init(name: "limit", value: String(limit))
            ]
        )
        return try EFAParser.departures(from: data, requestedStop: stop)
    }

    /// Lädt die vollständige Haltefolge nur für eine geöffnete Fahrt. Der
    /// VRR-DM-Request liefert sie trotz `includeCompleteStopSeq` nicht für jede
    /// Abfahrt; TripStopTimes ist dafür die dokumentierte Detailquelle.
    func details(for departure: Departure) async throws -> Departure {
        guard departure.route.count < 2,
              let lineID = departure.serviceLineID,
              let stopID = departure.serviceStopID,
              let tripCode = departure.tripCode else { return departure }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        formatter.dateFormat = "yyyyMMdd"
        let date = formatter.string(from: departure.plannedTime)
        formatter.dateFormat = "HHmm"
        let time = formatter.string(from: departure.plannedTime)

        let data = try await request(
            endpoint: "XML_TRIPSTOPTIMES_REQUEST",
            queryItems: [
                .init(name: "outputFormat", value: "rapidJSON"),
                .init(name: "version", value: Self.interfaceVersion),
                .init(name: "language", value: "de"),
                .init(name: "line", value: lineID),
                .init(name: "stopID", value: stopID),
                .init(name: "tripCode", value: tripCode),
                .init(name: "date", value: date),
                .init(name: "time", value: time),
                .init(name: "tStOTType", value: "ALL"),
                .init(name: "useRealtime", value: "1"),
                .init(name: "coordOutputFormat", value: "WGS84[dd.ddddd]")
            ]
        )
        let route = try EFAParser.journeyStops(from: data)
        guard !route.isEmpty else { return departure }
        var enriched = departure
        enriched.route = route
        return enriched
    }

    func searchLines(query: String, limit: Int = 30) async throws -> [TransitLine] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let data = try await request(
            endpoint: "XML_SERVINGLINES_REQUEST",
            queryItems: [
                .init(name: "outputFormat", value: "rapidJSON"),
                .init(name: "version", value: Self.interfaceVersion),
                .init(name: "language", value: "de"),
                .init(name: "mode", value: "direct"),
                .init(name: "lineReqType", value: "1"),
                .init(name: "lineName", value: clean),
                .init(name: "lsShowTrainsExplicit", value: "1")
            ]
        )
        return try EFAParser.lines(from: data, matching: clean, limit: limit)
    }

    func stops(for line: TransitLine, limit: Int = 250) async throws -> [TransitStop] {
        let data = try await request(
            endpoint: "XML_LINESTOP_REQUEST",
            queryItems: [
                .init(name: "outputFormat", value: "rapidJSON"),
                .init(name: "version", value: Self.interfaceVersion),
                .init(name: "language", value: "de"),
                .init(name: "line", value: line.id),
                .init(name: "allStopInfo", value: "1"),
                .init(name: "coordOutputFormat", value: "WGS84[dd.ddddd]")
            ]
        )
        return try EFAParser.stops(from: data, limit: limit)
    }

    private func request(endpoint: String, queryItems: [URLQueryItem]) async throws -> Data {
        var lastError: Error?

        for candidate in candidateBaseURLs {
            do {
                guard var components = URLComponents(string: candidate + "/" + endpoint) else {
                    throw EFAError.invalidBaseURL
                }
                components.queryItems = queryItems
                guard let url = components.url else { throw EFAError.invalidRequest }

                var request = URLRequest(
                    url: url,
                    cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                    timeoutInterval: timeout
                )
                request.setValue("Abfahrt-iOS/2.0 (+https://github.com/Robin9094707/Abfahrt)", forHTTPHeaderField: "User-Agent")
                request.setValue("application/json", forHTTPHeaderField: "Accept")

                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw EFAError.invalidResponse }
                guard (200...299).contains(http.statusCode) else {
                    throw EFAError.httpStatus(http.statusCode)
                }
                guard !data.isEmpty else { throw EFAError.emptyResponse }
                try EFAParser.validate(data)
                return data
            } catch {
                lastError = error
            }
        }

        throw lastError ?? EFAError.unavailable
    }

    private var candidateBaseURLs: [String] {
        let clean = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if clean == Self.officialTestBaseURL {
            return [clean, Self.communityFallbackBaseURL]
        }
        return [clean]
    }
}

enum EFAError: LocalizedError, Equatable {
    case invalidBaseURL
    case invalidRequest
    case invalidResponse
    case httpStatus(Int)
    case emptyResponse
    case malformedJSON
    case service(String)
    case noResults
    case unavailable

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL: "Die eingestellte VRR-Serveradresse ist ungültig."
        case .invalidRequest: "Die Anfrage an die Fahrplanauskunft konnte nicht erstellt werden."
        case .invalidResponse: "Der Fahrplanserver hat keine gültige Antwort gesendet."
        case .httpStatus(let status): "Der Fahrplanserver antwortet mit HTTP \(status)."
        case .emptyResponse: "Der Fahrplanserver hat eine leere Antwort gesendet."
        case .malformedJSON: "Die Echtzeitdaten konnten nicht gelesen werden."
        case .service(let message): message
        case .noResults: "Keine passenden Fahrplandaten gefunden."
        case .unavailable: "Die VRR-Echtzeitdaten sind momentan nicht erreichbar."
        }
    }
}

enum EFAParser {
    static func validate(_ data: Data) throws {
        let object = try JSONSerialization.jsonObject(with: data)
        guard object is [String: Any] || object is [Any] else { throw EFAError.malformedJSON }
        if let message = serviceError(in: object) { throw EFAError.service(message) }
    }

    static func stops(
        from data: Data,
        origin: TransitCoordinate? = nil,
        limit: Int = 50
    ) throws -> [TransitStop] {
        let root = try JSONSerialization.jsonObject(with: data)
        if let message = serviceError(in: root) { throw EFAError.service(message) }

        let arrays = arrays(named: ["locations", "stopLocationOrCoordLocation", "stopSequence"], in: root)
        let candidates = arrays.flatMap { $0 }.compactMap { $0 as? [String: Any] }
        var seen = Set<String>()
        var result: [TransitStop] = []

        for dictionary in candidates {
            for location in locationDictionaries(from: dictionary) {
                guard var stop = parseStop(location), !seen.contains(stop.id) else { continue }
                if let origin, let coordinate = stop.coordinate {
                    stop.distanceMeters = haversine(origin, coordinate)
                }
                seen.insert(stop.id)
                result.append(stop)
            }
        }

        if result.isEmpty {
            for dictionary in allDictionaries(in: root) {
                guard looksLikeStop(dictionary), var stop = parseStop(dictionary), !seen.contains(stop.id) else { continue }
                if let origin, let coordinate = stop.coordinate {
                    stop.distanceMeters = haversine(origin, coordinate)
                }
                seen.insert(stop.id)
                result.append(stop)
            }
        }

        return Array(result.sorted { lhs, rhs in
            switch (lhs.distanceMeters, rhs.distanceMeters) {
            case let (a?, b?): a < b
            case (_?, nil): true
            case (nil, _?): false
            default: lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
        }.prefix(limit))
    }

    static func departures(from data: Data, requestedStop: TransitStop) throws -> [Departure] {
        let root = try JSONSerialization.jsonObject(with: data)
        if let message = serviceError(in: root) { throw EFAError.service(message) }

        let eventArrays = arrays(named: ["stopEvents", "departureList"], in: root)
        let dictionaries = eventArrays.flatMap { $0 }.compactMap { $0 as? [String: Any] }
        var result: [Departure] = []
        var seen = Set<String>()

        for dictionary in dictionaries {
            guard let departure = parseDeparture(dictionary, requestedStop: requestedStop),
                  !seen.contains(departure.id) else { continue }
            seen.insert(departure.id)
            result.append(departure)
        }

        return result
            .filter { $0.effectiveTime > Date().addingTimeInterval(-180) || $0.isCancelled }
            .sorted { $0.effectiveTime < $1.effectiveTime }
    }

    static func journeyStops(from data: Data) throws -> [JourneyStop] {
        let root = try JSONSerialization.jsonObject(with: data)
        if let message = serviceError(in: root) { throw EFAError.service(message) }
        let sequences = arrays(
            named: ["locationSequence", "stopSequence", "onwardLocations", "previousLocations"],
            in: root
        )
        for sequence in sequences.sorted(by: { $0.count > $1.count }) {
            let stops = parseJourneyStops(sequence)
            if !stops.isEmpty { return stops }
        }
        return []
    }

    static func lines(from data: Data, matching query: String, limit: Int) throws -> [TransitLine] {
        let root = try JSONSerialization.jsonObject(with: data)
        if let message = serviceError(in: root) { throw EFAError.service(message) }

        let dictionaries = allDictionaries(in: root)
        var seen = Set<String>()
        var lines: [TransitLine] = []

        for dictionary in dictionaries {
            let source = (dictionary["transportation"] as? [String: Any]) ?? dictionary
            guard let id = string(source["id"] ?? source["lineID"] ?? source["stateless"]),
                  let number = string(source["number"] ?? source["disassembledName"] ?? source["name"]),
                  !id.isEmpty, !number.isEmpty else { continue }

            let name = string(source["name"] ?? source["description"]) ?? number
            let destination = dictionaryValue(source["destination"]).flatMap {
                string($0["name"] ?? $0["disassembledName"])
            } ?? string(source["direction"])
            let product = dictionaryValue(source["product"])
            let mode = parseMode(
                number: number,
                productName: string(product?["name"] ?? source["productName"] ?? source["motType"]),
                productClass: int(product?["class"] ?? source["motType"])
            )
            let haystack = [number, name, destination ?? ""].joined(separator: " ")
            guard haystack.localizedCaseInsensitiveContains(query) else { continue }
            let key = "\(id)|\(destination ?? "")"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            lines.append(
                TransitLine(
                    id: id,
                    number: number,
                    name: name,
                    destination: destination,
                    mode: mode,
                    operatorName: dictionaryValue(source["operator"]).flatMap { string($0["name"]) }
                )
            )
        }

        return Array(lines.sorted {
            $0.number.localizedStandardCompare($1.number) == .orderedAscending
        }.prefix(limit))
    }

    private static func parseDeparture(
        _ dictionary: [String: Any],
        requestedStop: TransitStop
    ) -> Departure? {
        let transportation = dictionaryValue(dictionary["transportation"])
            ?? dictionaryValue(dictionary["servingLine"])
            ?? [:]
        let line = string(
            transportation["number"]
                ?? transportation["disassembledName"]
                ?? transportation["name"]
        ) ?? "–"
        let lineName = string(transportation["description"] ?? transportation["name"])
        let destinationDictionary = dictionaryValue(transportation["destination"])
        let destination = string(
            destinationDictionary?["name"]
                ?? destinationDictionary?["disassembledName"]
                ?? transportation["direction"]
                ?? dictionary["direction"]
        ) ?? "Unbekanntes Ziel"

        let planned = parseDate(dictionary["departureTimePlanned"])
            ?? parseClassicDate(dictionary["dateTime"])
            ?? parseDate(dictionary["plannedTime"])
        guard let planned else { return nil }
        let reportedEstimated = parseDate(dictionary["departureTimeEstimated"])
            ?? parseClassicDate(dictionary["realDateTime"])
            ?? parseDate(dictionary["estimatedTime"])

        var stop = requestedStop
        if let location = dictionaryValue(dictionary["location"]), let parsed = parseStop(location) {
            stop = parsed
        }

        let product = dictionaryValue(transportation["product"])
        let mode = parseMode(
            number: line,
            productName: string(product?["name"] ?? transportation["productName"] ?? transportation["motType"]),
            productClass: int(product?["class"] ?? transportation["motType"])
        )

        let realtimeStrings = stringArray(dictionary["realtimeStatus"])
        let transportationProperties = propertyMap(transportation["properties"])
        let properties = propertyMap(dictionary["properties"])
        let location = dictionaryValue(dictionary["location"])
        let locationProperties = propertyMap(location?["properties"])
        let parentProperties = propertyMap(dictionaryValue(location?["parent"])?["properties"])
        let delayValue = int(
            transportation["delay"]
                ?? dictionary["delay"]
                ?? propertyValue(in: [properties, transportationProperties], keys: ["delay", "Delay"])
        )
        let estimated: Date? = {
            if let reportedEstimated { return reportedEstimated }
            guard let delayValue, delayValue != -9999, abs(delayValue) <= 24 * 60 else { return nil }
            return planned.addingTimeInterval(TimeInterval(delayValue * 60))
        }()
        let isCancelled = bool(dictionary["isCancelled"])
            || realtimeStrings.contains(where: { $0.localizedCaseInsensitiveContains("CANCEL") })
            || string(dictionary["realtimeTripStatus"])?.localizedCaseInsensitiveContains("CANCEL") == true
            || delayValue == -9999
        let isRealtime = bool(dictionary["isRealtimeControlled"])
            || estimated != nil
            || !realtimeStrings.isEmpty
            || (delayValue != nil && delayValue != -9999)

        let platform = string(
            dictionary["platform"]
                ?? dictionary["platformName"]
                ?? propertyValue(
                    in: [properties, locationProperties],
                    keys: ["platformActual", "actualPlatformName", "platformName", "platform", "stopPosition"]
                )
        )
        let plannedPlatform = string(
            dictionary["platformPlanned"]
                ?? propertyValue(
                    in: [properties, locationProperties],
                    keys: ["plannedPlatformName", "platformPlanned", "plannedPlatform", "stoppingPointPlanned"]
                )
        )

        let route = parseRoute(dictionary)
        let messages = parseMessages(dictionary)
        let operatorName = dictionaryValue(transportation["operator"]).flatMap {
            string($0["name"] ?? $0["disassembledName"])
        }
        let externalID = string(dictionary["id"] ?? dictionary["stopEventId"] ?? properties["AVMSTripID"])
        let stableID = externalID ?? [stop.id, line, String(Int(planned.timeIntervalSince1970)), destination]
            .joined(separator: "|")

        let originDictionary = dictionaryValue(transportation["origin"])
        let serviceStopID = string(
            propertyValue(in: [locationProperties, parentProperties, properties], keys: ["stopId", "stopID"])
        ) ?? stop.id

        return Departure(
            id: stableID,
            stop: stop,
            line: line,
            lineName: lineName,
            destination: destination,
            mode: mode,
            plannedTime: planned,
            estimatedTime: estimated,
            platform: platform,
            plannedPlatform: plannedPlatform,
            operatorName: operatorName,
            isRealtime: isRealtime,
            isCancelled: isCancelled,
            route: route,
            messages: messages,
            serviceLineID: string(transportation["id"] ?? transportation["lineID"] ?? transportation["stateless"]),
            serviceStopID: serviceStopID,
            tripCode: string(propertyValue(in: [transportationProperties, properties], keys: ["tripCode", "TripCode"])),
            origin: string(originDictionary?["name"] ?? originDictionary?["disassembledName"]),
            trainNumber: string(propertyValue(in: [transportationProperties, properties], keys: ["trainNumber", "vehicleNumber"])),
            occupancy: string(propertyValue(in: [locationProperties, properties], keys: ["occupancy", "occupancyStatus"]))
        )
    }

    private static func parseRoute(_ dictionary: [String: Any]) -> [JourneyStop] {
        let previous = (dictionary["previousLocations"] as? [Any]) ?? []
        let onward = (dictionary["onwardLocations"] as? [Any])
            ?? (dictionary["stopSequence"] as? [Any])
            ?? []
        return parseJourneyStops(previous + onward)
    }

    private static func parseJourneyStops(_ values: [Any]) -> [JourneyStop] {
        var seen = Set<String>()

        return values.compactMap { value -> JourneyStop? in
            guard let item = value as? [String: Any] else { return nil }
            let location = dictionaryValue(item["location"]) ?? item
            guard let stop = parseStop(location) else { return nil }
            let key = "\(stop.id)|\(parseDate(item["arrivalTimePlanned"])?.timeIntervalSince1970 ?? 0)"
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            let itemProperties = propertyMap(item["properties"])
            return JourneyStop(
                id: key,
                name: stop.displayName,
                coordinate: stop.coordinate,
                plannedArrival: parseDate(item["arrivalTimePlanned"]) ?? parseClassicDate(item["arrivalDateTime"]),
                estimatedArrival: parseDate(item["arrivalTimeEstimated"]) ?? parseClassicDate(item["realArrivalDateTime"]),
                plannedDeparture: parseDate(item["departureTimePlanned"]) ?? parseClassicDate(item["departureDateTime"]),
                estimatedDeparture: parseDate(item["departureTimeEstimated"]) ?? parseClassicDate(item["realDepartureDateTime"]),
                platform: string(
                    item["platform"]
                        ?? item["platformName"]
                        ?? propertyValue(
                            in: [itemProperties],
                            keys: ["platformName", "platform", "plannedPlatformName", "stoppingPointPlanned"]
                        )
                ),
                isCancelled: bool(item["isCancelled"])
                    || stringArray(item["realtimeStatus"]).contains(where: {
                        $0.localizedCaseInsensitiveContains("CANCEL")
                    })
            )
        }
    }

    private static func parseMessages(_ dictionary: [String: Any]) -> [ServiceMessage] {
        let messageArrays = arrays(named: ["infos", "messages", "infoLinks", "serviceMessages"], in: dictionary)
        var seen = Set<String>()
        var result: [ServiceMessage] = []

        for array in messageArrays {
            for value in array {
                guard let item = value as? [String: Any] else { continue }
                let title = string(item["subtitle"] ?? item["title"] ?? item["name"] ?? item["infoText"])
                let detail = string(item["content"] ?? item["description"] ?? item["text"])
                guard let title = title ?? detail, !title.isEmpty, !seen.contains(title) else { continue }
                seen.insert(title)
                result.append(
                    ServiceMessage(
                        id: string(item["id"] ?? item["infoID"]) ?? title,
                        title: title,
                        detail: detail == title ? nil : detail,
                        isWarning: bool(item["isWarning"])
                            || title.localizedCaseInsensitiveContains("Störung")
                    )
                )
            }
        }
        return result
    }

    private static func parseStop(_ dictionary: [String: Any]) -> TransitStop? {
        let type = string(dictionary["type"] ?? dictionary["anyType"] ?? dictionary["objectType"])?.lowercased()
        if let type, ["poi", "street", "address", "locality"].contains(where: { type.contains($0) }) {
            return nil
        }

        if let type, (type.contains("platform") || type.contains("track") || type.contains("bus_point")),
           let parent = dictionaryValue(dictionary["parent"]), var stop = parseStop(parent) {
            stop.coordinate = parseCoordinate(dictionary["coord"] ?? dictionary["coordinate"]) ?? stop.coordinate
            return stop
        }

        guard let id = string(
            dictionary["id"]
                ?? dictionary["stateless"]
                ?? dictionary["stopID"]
                ?? dictionary["globalId"]
        ), !id.isEmpty else { return nil }
        let parent = dictionaryValue(dictionary["parent"])
        let rawName = string(dictionary["disassembledName"] ?? dictionary["name"] ?? dictionary["object"])
        guard let rawName, !rawName.isEmpty else { return nil }
        let locality = string(parent?["name"] ?? dictionary["place"] ?? dictionary["locality"])
        let coordinate = parseCoordinate(dictionary["coord"] ?? dictionary["coordinate"])
        var productModes: [TransitMode] = []

        if let products = dictionary["productClasses"] as? [Any] {
            productModes = products.compactMap { value in
                if let number = int(value) { return parseMode(number: "", productName: nil, productClass: number) }
                return parseMode(number: "", productName: string(value), productClass: nil)
            }
        }
        if productModes.isEmpty, let products = dictionary["products"] as? [Any] {
            productModes = products.compactMap { value in
                guard let product = value as? [String: Any] else { return nil }
                return parseMode(
                    number: "",
                    productName: string(product["name"]),
                    productClass: int(product["class"])
                )
            }
        }
        productModes = Array(Set(productModes)).sorted { $0.rawValue < $1.rawValue }

        let properties = propertyMap(dictionary["properties"])
        let distance = double(dictionary["distance"] ?? properties["distance"])
        return TransitStop(
            id: id,
            name: rawName,
            locality: locality,
            coordinate: coordinate,
            distanceMeters: distance,
            productModes: productModes
        )
    }

    private static func parseMode(
        number: String,
        productName: String?,
        productClass: Int?
    ) -> TransitMode {
        let text = "\(number) \(productName ?? "")".folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "de_DE")
        ).lowercased()

        if text.contains("ice") || text.contains("ic ") || text.contains("ec ") || text.contains("fern") {
            return .train
        }
        if text.contains("regional") || text.contains(" re") || text.hasPrefix("re") || text.contains(" rb") || text.hasPrefix("rb") {
            return .regionalTrain
        }
        if text.contains("s-bahn") || number.uppercased().hasPrefix("S") { return .sBahn }
        if text.contains("u-bahn") || number.uppercased().hasPrefix("U") { return .uBahn }
        if text.contains("tram") || text.contains("strassenbahn") || text.contains("straßenbahn") { return .tram }
        if text.contains("bus") || text.contains("nachtbus") { return .bus }
        if text.contains("fahre") || text.contains("fähre") || text.contains("ship") { return .ferry }
        if text.contains("taxi") { return .taxi }

        switch productClass {
        case 0: return .train
        case 1: return .sBahn
        case 2: return .uBahn
        case 3, 4: return .tram
        case 5, 6, 7: return .bus
        case 10: return .ferry
        default: return .unknown
        }
    }

    private static func serviceError(in root: Any) -> String? {
        let arrays = arrays(named: ["systemMessages", "messages"], in: root)
        for item in arrays.flatMap({ $0 }).compactMap({ $0 as? [String: Any] }) {
            let type = string(item["type"])?.lowercased()
            let text = string(item["error"] ?? item["text"] ?? item["message"])
            if type == "error", let text, !text.isEmpty { return text }
        }
        return nil
    }

    private static func arrays(named names: Set<String>, in root: Any) -> [[Any]] {
        var result: [[Any]] = []
        if let dictionary = root as? [String: Any] {
            for (key, value) in dictionary {
                if names.contains(key), let array = value as? [Any] { result.append(array) }
                result.append(contentsOf: arrays(named: names, in: value))
            }
        } else if let array = root as? [Any] {
            for value in array { result.append(contentsOf: arrays(named: names, in: value)) }
        }
        return result
    }

    private static func allDictionaries(in root: Any) -> [[String: Any]] {
        var result: [[String: Any]] = []
        if let dictionary = root as? [String: Any] {
            result.append(dictionary)
            for value in dictionary.values { result.append(contentsOf: allDictionaries(in: value)) }
        } else if let array = root as? [Any] {
            for value in array { result.append(contentsOf: allDictionaries(in: value)) }
        }
        return result
    }

    private static func locationDictionaries(from dictionary: [String: Any]) -> [[String: Any]] {
        var result = [dictionary]
        if let assigned = dictionary["assignedStops"] as? [Any] {
            result.append(contentsOf: assigned.compactMap { $0 as? [String: Any] })
        }
        if let location = dictionary["location"] as? [String: Any] { result.append(location) }
        return result
    }

    private static func looksLikeStop(_ dictionary: [String: Any]) -> Bool {
        let type = string(dictionary["type"] ?? dictionary["objectType"])?.lowercased() ?? ""
        return type.contains("stop") || dictionary["stopID"] != nil || dictionary["assignedStops"] != nil
    }

    private static func parseCoordinate(_ value: Any?) -> TransitCoordinate? {
        if let array = value as? [Any], array.count >= 2,
           let first = double(array[0]), let second = double(array[1]) {
            return TransitCoordinate.normalized(first: first, second: second, preferFirstAsLatitude: true)
        }
        if let dictionary = value as? [String: Any] {
            let latitude = double(dictionary["latitude"] ?? dictionary["lat"] ?? dictionary["y"])
            let longitude = double(dictionary["longitude"] ?? dictionary["lon"] ?? dictionary["lng"] ?? dictionary["x"])
            if let latitude, let longitude {
                let coordinate = TransitCoordinate(latitude: latitude, longitude: longitude)
                return coordinate.isValid ? coordinate : nil
            }
        }
        if let text = string(value) {
            let parts = text.split(separator: ":")
            if parts.count >= 2, let first = Double(parts[0]), let second = Double(parts[1]) {
                return TransitCoordinate.normalized(first: first, second: second, preferFirstAsLatitude: false)
            }
        }
        return nil
    }

    private static func parseDate(_ value: Any?) -> Date? {
        guard let text = string(value), !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }

        for format in ["yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyyMMddHHmm"] {
            let legacy = DateFormatter()
            legacy.locale = Locale(identifier: "en_US_POSIX")
            legacy.timeZone = TimeZone(identifier: "Europe/Berlin")
            legacy.dateFormat = format
            if let date = legacy.date(from: text) { return date }
        }
        return nil
    }

    private static func parseClassicDate(_ value: Any?) -> Date? {
        guard let dictionary = value as? [String: Any],
              let hour = int(dictionary["hour"]), let minute = int(dictionary["minute"]) else { return nil }
        let now = Date()
        let calendar = Calendar(identifier: .gregorian)
        var components = calendar.dateComponents(in: TimeZone(identifier: "Europe/Berlin") ?? .current, from: now)
        components.year = int(dictionary["year"]) ?? components.year
        components.month = int(dictionary["month"]) ?? components.month
        components.day = int(dictionary["day"]) ?? components.day
        components.hour = hour
        components.minute = minute
        components.second = 0
        guard var date = calendar.date(from: components) else { return nil }
        if dictionary["day"] == nil, date < now.addingTimeInterval(-6 * 60 * 60) {
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        }
        return date
    }

    private static func propertyMap(_ value: Any?) -> [String: Any] {
        if let dictionary = value as? [String: Any] { return dictionary }
        guard let array = value as? [Any] else { return [:] }
        var result: [String: Any] = [:]
        for item in array.compactMap({ $0 as? [String: Any] }) {
            if let key = string(item["id"] ?? item["name"] ?? item["key"]), let value = item["value"] {
                result[key] = value
            }
        }
        return result
    }

    private static func propertyValue(in maps: [[String: Any]], keys: [String]) -> Any? {
        for map in maps {
            for key in keys {
                if let value = map[key] { return value }
                if let match = map.first(where: { $0.key.localizedCaseInsensitiveCompare(key) == .orderedSame }) {
                    return match.value
                }
            }
        }
        return nil
    }

    private static func dictionaryValue(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let string as String: return string.trimmingCharacters(in: .whitespacesAndNewlines)
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    private static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string.replacingOccurrences(of: ",", with: ".")) }
        return nil
    }

    private static func bool(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String { return ["1", "true", "yes", "cancelled"].contains(string.lowercased()) }
        return false
    }

    private static func stringArray(_ value: Any?) -> [String] {
        guard let array = value as? [Any] else { return [] }
        return array.compactMap(string)
    }

    private static func haversine(_ a: TransitCoordinate, _ b: TransitCoordinate) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let deltaLat = (b.latitude - a.latitude) * .pi / 180
        let deltaLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(deltaLat / 2) * sin(deltaLat / 2)
            + cos(lat1) * cos(lat2) * sin(deltaLon / 2) * sin(deltaLon / 2)
        return earthRadius * 2 * atan2(sqrt(h), sqrt(1 - h))
    }
}
