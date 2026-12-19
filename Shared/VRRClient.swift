import Foundation

/// Direkter Zugriff auf die öffentliche VRR-EFA-Schnittstelle (RapidJSON).
/// Es wird kein eigener Server benötigt – alle Anfragen gehen vom iPhone
/// bzw. vom Widget direkt an den VRR.
struct VRRClient: Sendable {
    static let endpoints = [
        "https://openservice-test.vrr.de/openservice",
        "https://efa.vrr.de/vrr"
    ]
    static let interfaceVersion = "10.4.18.18"

    var timeout: TimeInterval = 15

    // MARK: Requests

    func searchStops(_ query: String, limit: Int = 25) async throws -> [Stop] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return [] }
        let data = try await request("XML_STOPFINDER_REQUEST", [
            "type_sf": "any",
            "name_sf": clean,
            "anyMaxSizeHitList": String(limit),
            "anyObjFilter_sf": "2"
        ])
        return VRRParser.stops(from: data, origin: nil, limit: limit, sortByDistance: false)
    }

    func nearbyStops(around point: GeoPoint, radius: Double, limit: Int = 30) async throws -> [Stop] {
        let data = try await request("XML_COORD_REQUEST", [
            "coord": String(format: "%.6f:%.6f:WGS84[dd.ddddd]", point.longitude, point.latitude),
            "inclFilter": "1",
            "type_1": "STOP",
            "radius_1": String(Int(radius)),
            "max": String(limit)
        ])
        return VRRParser.stops(from: data, origin: point, limit: limit, sortByDistance: true)
    }

    func departures(for stop: Stop, limit: Int = 40, at date: Date? = nil) async throws -> [Departure] {
        var parameters = [
            "version": Self.interfaceVersion,
            "type_dm": "stop",
            "name_dm": stop.id,
            "mode": "direct",
            "useProxFootSearch": "0",
            "useRealtime": "1",
            "limit": String(limit)
        ]
        if let date {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
            formatter.dateFormat = "yyyyMMdd"
            parameters["itdDate"] = formatter.string(from: date)
            formatter.dateFormat = "HHmm"
            parameters["itdTime"] = formatter.string(from: date)
            parameters["itdDateTimeDepArr"] = "dep"
        }
        let data = try await request("XML_DM_REQUEST", parameters)
        return try VRRParser.departures(from: data, requestedStop: stop, keepPast: date != nil)
    }

    /// Fahrweg einer Linie entlang der Straßen/Schienen (mehrere Teilstücke möglich).
    func lineGeometry(lineID: String) async throws -> [[GeoPoint]] {
        let data = try await request("XML_GEOOBJECT_REQUEST", [
            "version": Self.interfaceVersion,
            "line": lineID,
            "lineReqType": "1",
            "returnSinglePathPerLine": "0",
            "hideBannedLines": "1"
        ])
        return VRRParser.geometry(from: data)
    }

    /// Alle aktuellen Störungs- und Betriebsmeldungen des VRR.
    func serviceMessages() async throws -> [ServiceMessage] {
        let data = try await request("XML_ADDINFO_REQUEST", [
            "version": Self.interfaceVersion,
            "filterPublicationStatus": "current",
            "filterValid": "1"
        ], timeout: 40)
        return VRRParser.serviceMessages(from: data)
    }

    /// Komplette Haltefolge einer Fahrt inkl. Echtzeit.
    func route(for departure: Departure) async throws -> [JourneyStop] {
        guard let lineID = departure.lineID,
              let stopID = departure.numericStopID,
              let tripCode = departure.tripCode else { return [] }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        formatter.dateFormat = "yyyyMMdd"
        let date = formatter.string(from: departure.plannedTime)
        formatter.dateFormat = "HHmm"
        let time = formatter.string(from: departure.plannedTime)

        let data = try await request("XML_TRIPSTOPTIMES_REQUEST", [
            "version": Self.interfaceVersion,
            "line": lineID,
            "stopID": stopID,
            "tripCode": tripCode,
            "date": date,
            "time": time,
            "tStOTType": "ALL",
            "useRealtime": "1"
        ])
        return VRRParser.journey(from: data)
    }

    // MARK: Transport

    /// Für Erweiterungen in anderen Dateien (Routenplanung).
    func requestData(_ endpoint: String, _ parameters: [String: String], timeout: TimeInterval? = nil) async throws -> Data {
        try await request(endpoint, parameters, timeout: timeout)
    }

    private func request(_ endpoint: String, _ parameters: [String: String], timeout: TimeInterval? = nil) async throws -> Data {
        var lastError: Error = VRRError.unavailable
        var items = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        items += [
            URLQueryItem(name: "outputFormat", value: "rapidJSON"),
            URLQueryItem(name: "language", value: "de"),
            URLQueryItem(name: "coordOutputFormat", value: "WGS84[dd.ddddd]")
        ]

        for base in Self.endpoints {
            do {
                guard var components = URLComponents(string: "\(base)/\(endpoint)") else {
                    throw VRRError.invalidRequest
                }
                components.queryItems = items
                guard let url = components.url else { throw VRRError.invalidRequest }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout ?? self.timeout)
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.setValue("Abfahrt-iOS/3.5", forHTTPHeaderField: "User-Agent")

                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw VRRError.invalidResponse }
                guard (200...299).contains(http.statusCode) else { throw VRRError.http(http.statusCode) }
                guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                    throw VRRError.malformed
                }
                return data
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}

enum VRRError: LocalizedError, Equatable {
    case invalidRequest
    case invalidResponse
    case http(Int)
    case malformed
    case service(String)
    case unavailable

    var errorDescription: String? {
        switch self {
        case .invalidRequest: "Die Anfrage konnte nicht erstellt werden."
        case .invalidResponse: "Der VRR hat keine gültige Antwort gesendet."
        case .http(let code): "Der VRR-Server antwortet gerade nicht (HTTP \(code))."
        case .malformed: "Die Echtzeitdaten konnten nicht gelesen werden."
        case .service(let text): text
        case .unavailable: "Die VRR-Echtzeitdaten sind gerade nicht erreichbar."
        }
    }
}

// MARK: - Parser

enum VRRParser {
    typealias JSON = [String: Any]

    // MARK: Stops

    static func stops(from data: Data, origin: GeoPoint?, limit: Int, sortByDistance: Bool) -> [Stop] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { return [] }
        var locations = (root["locations"] as? [Any] ?? []).compactMap { $0 as? JSON }
        if !sortByDistance {
            // Beste Treffer der Suche zuerst (stabil sortiert).
            locations = locations.enumerated().sorted { lhs, rhs in
                let left = int(lhs.element["matchQuality"]) ?? 0
                let right = int(rhs.element["matchQuality"]) ?? 0
                return left == right ? lhs.offset < rhs.offset : left > right
            }.map(\.element)
        }
        var seen = Set<String>()
        var result: [Stop] = []

        for location in locations {
            let candidates = [location] + ((location["assignedStops"] as? [Any])?.compactMap { $0 as? JSON } ?? [])
            for candidate in candidates {
                guard var stop = parseStop(candidate), seen.insert(stop.id).inserted else { continue }
                if let origin, let coordinate = stop.coordinate {
                    stop.distance = origin.distance(to: coordinate)
                }
                result.append(stop)
            }
        }

        if sortByDistance {
            result.sort { ($0.distance ?? .infinity) < ($1.distance ?? .infinity) }
        }
        return Array(result.prefix(limit))
    }

    static func parseStop(_ json: JSON) -> Stop? {
        let type = (string(json["type"]) ?? "stop").lowercased()
        if type == "platform" || type == "track", let parent = json["parent"] as? JSON {
            return parseStop(parent)
        }
        guard type == "stop" || type == "any" || type == "stopid" else { return nil }
        guard let id = string(json["id"]), !id.isEmpty else { return nil }

        let parent = json["parent"] as? JSON
        let locality = string(parent?["name"])
        var name = string(json["disassembledName"]) ?? string(json["name"]) ?? ""
        if let locality, name.hasPrefix(locality + ", ") {
            name = String(name.dropFirst(locality.count + 2))
        }
        guard !name.isEmpty else { return nil }

        var modes = Set<TransitMode>()
        for value in json["productClasses"] as? [Any] ?? [] {
            if let productClass = int(value) { modes.insert(transitMode(productClass: productClass, number: "", productName: nil)) }
        }

        let properties = json["properties"] as? JSON
        return Stop(
            id: id,
            name: name,
            locality: locality,
            coordinate: coordinate(json["coord"]),
            distance: double(json["distance"] ?? properties?["distance"]),
            modes: modes.sorted { $0.sortOrder < $1.sortOrder }
        )
    }

    // MARK: Departures

    static func departures(from data: Data, requestedStop: Stop, keepPast: Bool = false) throws -> [Departure] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? JSON else { throw VRRError.malformed }
        let events = (root["stopEvents"] as? [Any] ?? []).compactMap { $0 as? JSON }
        if events.isEmpty, let message = serviceError(root) { throw VRRError.service(message) }

        var seen = Set<String>()
        var result: [Departure] = []
        for event in events {
            guard let departure = parseDeparture(event, requestedStop: requestedStop),
                  seen.insert(departure.id).inserted else { continue }
            result.append(departure)
        }
        let cutoff = Date().addingTimeInterval(-90)
        return result
            .filter { keepPast || $0.time >= cutoff }
            .sorted { $0.time < $1.time }
    }

    static func parseDeparture(_ event: JSON, requestedStop: Stop) -> Departure? {
        guard let planned = date(event["departureTimePlanned"]) else { return nil }
        let transportation = event["transportation"] as? JSON ?? [:]
        let product = transportation["product"] as? JSON
        let location = event["location"] as? JSON
        let locationProperties = location?["properties"] as? JSON ?? [:]
        let transportProperties = transportation["properties"] as? JSON ?? [:]

        let number = string(transportation["number"])
            ?? string(transportation["disassembledName"])
            ?? string(transportation["name"])
            ?? "?"
        let line = number
        let mode = transitMode(
            productClass: int(product?["class"]),
            number: number,
            productName: string(product?["name"])
        )

        let destination = string((transportation["destination"] as? JSON)?["name"])
            ?? string(transportation["direction"])
            ?? "Unbekanntes Ziel"
        let origin = string((transportation["origin"] as? JSON)?["name"])

        var estimated = date(event["departureTimeEstimated"])
        if estimated == nil, let delay = int(transportation["delay"] ?? event["delay"]), abs(delay) < 24 * 60 {
            estimated = planned.addingTimeInterval(TimeInterval(delay * 60))
        }

        let realtimeStatus = stringArray(event["realtimeStatus"]) + stringArray(locationProperties["realtimeStatus"])
        let isCancelled = bool(event["isCancelled"])
            || realtimeStatus.contains { $0.localizedCaseInsensitiveContains("CANCEL") }
        let isRealtime = bool(event["isRealtimeControlled"]) || estimated != nil

        // Steig mit eigener Koordinate
        var platform: Platform?
        if let location {
            let label = string(locationProperties["platformName"])
                ?? string(locationProperties["platform"])
                ?? ((string(location["type"]) == "platform") ? string(location["disassembledName"]) : nil)
            if let label, !label.isEmpty, label != "0" {
                platform = Platform(
                    id: string(location["id"]) ?? label,
                    label: cleanPlatform(label),
                    coordinate: coordinate(location["coord"])
                )
            }
        }
        let plannedPlatform = string(locationProperties["plannedPlatformName"]).map(cleanPlatform)

        var stop = requestedStop
        if let location, let parsed = parseStop(location), parsed.id == requestedStop.id || requestedStop.name.isEmpty {
            stop.coordinate = stop.coordinate ?? parsed.coordinate
        }

        let lineID = string(transportation["id"])
        let directionCode = lineID.flatMap(directionCode(fromLineID:))
        let tripCode = string(transportProperties["tripCode"])
        let numericStopID = string(locationProperties["stopId"])
            ?? string((location?["parent"] as? JSON).flatMap { ($0["properties"] as? JSON)?["stopId"] })

        let id = [
            lineID ?? number,
            tripCode ?? destination,
            String(Int(planned.timeIntervalSince1970))
        ].joined(separator: "|")

        return Departure(
            id: id,
            stop: stop,
            platform: platform,
            plannedPlatformLabel: plannedPlatform,
            line: line,
            lineID: lineID,
            lineName: string(transportation["description"]) ?? string(transportProperties["trainName"]),
            directionCode: directionCode,
            destination: destination,
            origin: origin,
            mode: mode,
            plannedTime: planned,
            estimatedTime: estimated,
            isRealtime: isRealtime,
            isCancelled: isCancelled,
            messages: messages(event),
            tripCode: tripCode,
            numericStopID: numericStopID,
            operatorName: string((transportation["operator"] as? JSON)?["name"]),
            trainName: string(transportProperties["trainName"]),
            trainNumber: string(transportProperties["trainNumber"]),
            trainType: string(transportProperties["trainType"]),
            serviceHints: (event["hints"] as? [JSON])?.compactMap { hint in
                string(hint["content"]).map(stripHTML)
            }
        )
    }

    /// `dvg:21923: :R:j26` → `R` (Hin-/Rückrichtung).
    static func directionCode(fromLineID id: String) -> String? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count >= 4 else { return nil }
        let code = parts[3].uppercased()
        return ["H", "R"].contains(code) ? code : nil
    }

    // MARK: Journey

    static func journey(from data: Data) -> [JourneyStop] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { return [] }
        let transportation = root["transportation"] as? JSON
        let sequence = (transportation?["locationSequence"] as? [Any])
            ?? (root["locationSequence"] as? [Any])
            ?? []
        return journeyStops(from: sequence)
    }

    /// Halte aus `locationSequence` (Fahrtverlauf) oder `stopSequence` (Routenplanung).
    static func journeyStops(from sequence: [Any]) -> [JourneyStop] {
        var result: [JourneyStop] = []
        for (index, value) in sequence.enumerated() {
            guard let item = value as? JSON else { continue }
            let parent = item["parent"] as? JSON
            let stopJSON = (string(item["type"]) == "stop") ? item : (parent ?? item)
            let stopID = string(stopJSON["id"]) ?? string(item["id"]) ?? "\(index)"
            let locality = string((stopJSON["parent"] as? JSON)?["name"])
            var name = string(stopJSON["disassembledName"]) ?? string(stopJSON["name"]) ?? "Halt"
            if let locality, name.hasPrefix(locality + ", ") { name = String(name.dropFirst(locality.count + 2)) }
            let properties = item["properties"] as? JSON ?? [:]
            let platformLabel = string(properties["platformName"]) ?? string(properties["platform"])
                ?? (string(item["type"]) == "platform" ? string(item["disassembledName"]) : nil)

            result.append(
                JourneyStop(
                    id: "\(index)|\(stopID)",
                    stopID: stopID,
                    name: name,
                    locality: locality,
                    coordinate: coordinate(item["coord"]) ?? coordinate(stopJSON["coord"]),
                    platformLabel: platformLabel.map(cleanPlatform),
                    plannedArrival: date(item["arrivalTimePlanned"]),
                    estimatedArrival: date(item["arrivalTimeEstimated"]),
                    plannedDeparture: date(item["departureTimePlanned"]),
                    estimatedDeparture: date(item["departureTimeEstimated"]),
                    isCancelled: bool(item["isCancelled"])
                        || stringArray(item["realtimeStatus"]).contains { $0.localizedCaseInsensitiveContains("CANCEL") }
                )
            )
        }
        return result
    }

    // MARK: Geometrie

    static func geometry(from data: Data) -> [[GeoPoint]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { return [] }
        var result: [[GeoPoint]] = []
        for transportation in (root["transportations"] as? [Any] ?? []).compactMap({ $0 as? JSON }) {
            for path in transportation["coords"] as? [Any] ?? [] {
                let points = (path as? [Any] ?? []).compactMap { coordinate($0) }
                if points.count >= 2 { result.append(points) }
            }
        }
        return result
    }

    // MARK: Meldungen (ADDINFO)

    static func serviceMessages(from data: Data) -> [ServiceMessage] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { return [] }
        let infos = root["infos"] as? JSON
        let items = (infos?["current"] as? [Any] ?? root["infos"] as? [Any] ?? []).compactMap { $0 as? JSON }
        var result: [ServiceMessage] = []
        var seen = Set<String>()
        for item in items {
            let id = string(item["id"]) ?? UUID().uuidString
            guard seen.insert(id).inserted else { continue }
            let title = string(item["title"]) ?? string(item["subtitle"]) ?? string(item["urlText"]) ?? "Hinweis"
            let content = string(item["content"]).map(stripHTML)
            let affected = item["affected"] as? JSON ?? [:]
            let lineItems = (affected["lines"] as? [Any] ?? []).compactMap { $0 as? JSON }
            let stopItems = (affected["stops"] as? [Any] ?? []).compactMap { $0 as? JSON }
            let timestamps = item["timestamps"] as? JSON
            let validity = (timestamps?["validity"] as? [Any])?.first as? JSON
            let priority = string(item["priority"])
            let kind = string(item["type"])
            result.append(ServiceMessage(
                id: id,
                title: stripHTML(title),
                detail: content,
                isWarning: priority == "high" || priority == "veryHigh" || (kind?.contains("Blocking") ?? false),
                kind: kind,
                priority: priority,
                url: string(item["url"]),
                validFrom: date(validity?["from"]),
                validTo: date(validity?["to"]),
                lines: lineItems.compactMap { string($0["number"]) ?? string($0["disassembledName"]) }.map(Departure.canonical),
                lineKeys: lineItems.compactMap { string($0["id"]).flatMap(Departure.lineKey(fromID:)) },
                stopIDs: stopItems.compactMap { string($0["id"]) },
                stopNames: stopItems.compactMap { string($0["name"]) }
            ))
        }
        let order = ["veryHigh": 0, "high": 1, "normal": 2, "low": 3, "veryLow": 4]
        return result.sorted { (order[$0.priority ?? "normal"] ?? 2) < (order[$1.priority ?? "normal"] ?? 2) }
    }

    // MARK: Mode

    static func transitMode(productClass: Int?, number: String, productName: String?) -> TransitMode {
        let name = (productName ?? "").lowercased()
        let upper = number.uppercased().replacingOccurrences(of: " ", with: "")
        if name.contains("sev") || name.contains("ersatz") || productClass == 17 { return .replacementBus }

        switch productClass {
        case 0, 14, 15, 16:
            if upper.hasPrefix("RE") || upper.hasPrefix("RB") { return .regionalTrain }
            if upper.hasPrefix("S"), upper.dropFirst().allSatisfy(\.isNumber) { return .sBahn }
            return .longDistance
        case 13: return .regionalTrain
        case 1: return .sBahn
        case 2: return .uBahn
        case 3: return upper.hasPrefix("U") ? .uBahn : .tram
        case 4: return .tram
        case 5, 6, 7, 19: return .bus
        case 9: return .ferry
        case 10: return .onDemand
        default: break
        }

        if upper.hasPrefix("ICE") || upper.hasPrefix("IC") || upper.hasPrefix("EC") { return .longDistance }
        if upper.hasPrefix("RE") || upper.hasPrefix("RB") { return .regionalTrain }
        if upper.hasPrefix("S"), upper.dropFirst().allSatisfy(\.isNumber), upper.count > 1 { return .sBahn }
        if upper.hasPrefix("U"), upper.dropFirst().allSatisfy(\.isNumber), upper.count > 1 { return .uBahn }
        if name.contains("bus") { return .bus }
        if name.contains("tram") || name.contains("straßenbahn") || name.contains("stadtbahn") { return .tram }
        return productClass == nil ? .other : .bus
    }

    // MARK: Messages

    static func messages(_ event: JSON) -> [ServiceMessage] {
        var result: [ServiceMessage] = []
        var seen = Set<String>()
        for item in (event["infos"] as? [Any] ?? []).compactMap({ $0 as? JSON }) {
            let title = string(item["subtitle"]) ?? string(item["title"]) ?? "Hinweis"
            let content = string(item["content"]).map(stripHTML)
            let key = content ?? title
            guard seen.insert(key).inserted else { continue }
            result.append(ServiceMessage(
                id: string(item["id"]) ?? key,
                title: title,
                detail: content == title ? nil : content,
                isWarning: true
            ))
        }
        for item in (event["hints"] as? [Any] ?? []).compactMap({ $0 as? JSON }) {
            guard let content = string(item["content"]).map(stripHTML), seen.insert(content).inserted else { continue }
            result.append(ServiceMessage(id: content, title: content, detail: nil, isWarning: false))
        }
        return result
    }

    // MARK: Helpers

    static func serviceError(_ root: JSON) -> String? {
        for item in (root["systemMessages"] as? [Any] ?? []).compactMap({ $0 as? JSON }) {
            if string(item["type"])?.lowercased() == "error", let text = string(item["text"]), !text.isEmpty {
                return text
            }
        }
        return nil
    }

    static func cleanPlatform(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Gleis ", "Gl. ", "Gl.", "Steig ", "Bussteig ", "Bstg. "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    private static let entities: [String: String] = [
        "&nbsp;": " ", "&quot;": "\"", "&lt;": "<", "&gt;": ">", "&apos;": "'", "&#39;": "'",
        "&auml;": "ä", "&ouml;": "ö", "&uuml;": "ü", "&Auml;": "Ä", "&Ouml;": "Ö", "&Uuml;": "Ü",
        "&szlig;": "ß", "&euro;": "€", "&ndash;": "–", "&mdash;": "—", "&bdquo;": "„", "&ldquo;": "“",
        "&rdquo;": "”", "&hellip;": "…", "&middot;": "·", "&eacute;": "é", "&amp;": "&"
    ]

    static func stripHTML(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "<br ?/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</(p|div|li)>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<li>", with: "• ", options: .caseInsensitive)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        if result.contains("&") {
            for (entity, value) in entities where entity != "&amp;" {
                result = result.replacingOccurrences(of: entity, with: value)
            }
            result = result.replacingOccurrences(of: "&amp;", with: "&")
        }
        return result
            .replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n[ \\t]*\\n[\\s]*", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func coordinate(_ value: Any?) -> GeoPoint? {
        guard let array = value as? [Any], array.count >= 2,
              let first = double(array[0]), let second = double(array[1]) else { return nil }
        // RapidJSON liefert [Breite, Länge]. Plausibilitätsprüfung für NRW.
        let point = GeoPoint(latitude: first, longitude: second)
        if (45...56).contains(first), (2...16).contains(second) { return point }
        let swapped = GeoPoint(latitude: second, longitude: first)
        if (45...56).contains(second), (2...16).contains(first) { return swapped }
        return point.isValid ? point : nil
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(_ value: Any?) -> Date? {
        guard let text = string(value), !text.isEmpty else { return nil }
        return iso.date(from: text) ?? isoFractional.date(from: text)
    }

    static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        default:
            return nil
        }
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.replacingOccurrences(of: ",", with: ".")) }
        return nil
    }

    static func bool(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return ["1", "true", "yes"].contains(text.lowercased()) }
        return false
    }

    static func stringArray(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { string($0) }
    }
}
