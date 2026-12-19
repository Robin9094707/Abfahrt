import Foundation

/// Eine Linie in eine Richtung an der nächstgelegenen Haltestelle.
struct LineMatch: Identifiable, Hashable {
    let id: String
    var line: String
    var mode: TransitMode
    var destination: String
    var stop: Stop
    var departures: [Departure]
    var otherStops: [Stop]

    var next: Departure? { departures.first }
}

/// Eine Linie, die in der Nähe fährt (für die leere Suche).
struct NearbyLine: Identifiable, Hashable {
    var id: String { line }
    var line: String
    var mode: TransitMode
}

extension AppModel {
    // MARK: Linien-Suche

    /// Erkennt Eingaben wie „923“, „U79“, „SB 30“, „S1“, „RE 3“, „NE7“.
    static func looksLikeLine(_ query: String) -> Bool {
        let compact = query.uppercased().replacingOccurrences(of: " ", with: "")
        guard (1...8).contains(compact.count), compact.contains(where: \.isNumber) else { return compact == "SEV" }
        return compact.range(of: "^[A-Z]{0,3}[0-9]{1,5}[A-Z]?$", options: .regularExpression) != nil
    }

    /// Sucht eine Linie an den nächsten Haltestellen – getrennt nach Richtung.
    func searchLines(_ query: String) async -> [LineMatch] {
        let wanted = Departure.canonical(query)
        guard !wanted.isEmpty else { return [] }
        let stops = Array(nearbyStops.prefix(12))
        await withTaskGroup(of: Void.self) { group in
            for stop in stops where isBoardStale(stop, maxAge: 120) {
                group.addTask { await self.loadBoard(for: stop, limit: 40) }
            }
        }
        var exact = collectLines(in: stops) { $0 == wanted }
        if exact.isEmpty {
            exact = collectLines(in: stops) { $0.hasPrefix(wanted) }
        }
        return exact
    }

    private func collectLines(in stops: [Stop], where matches: (String) -> Bool) -> [LineMatch] {
        var groups: [String: LineMatch] = [:]
        var order: [String] = []
        let now = Date().addingTimeInterval(-30)
        for stop in stops {
            let departures = board(for: stop).departures.filter { matches($0.canonicalLine) && $0.time > now }
            var seenHere = Set<String>()
            for departure in departures {
                let key = "\(departure.canonicalLine)|\(departure.directionCode ?? departure.destination)"
                if var existing = groups[key] {
                    if existing.stop.id == stop.id {
                        if existing.departures.count < 4 { existing.departures.append(departure) }
                    } else if seenHere.insert(key).inserted, !existing.otherStops.contains(where: { $0.id == stop.id }) {
                        existing.otherStops.append(stop)
                    }
                    groups[key] = existing
                } else {
                    seenHere.insert(key)
                    order.append(key)
                    groups[key] = LineMatch(
                        id: key, line: departure.line, mode: departure.mode, destination: departure.destination,
                        stop: stop, departures: [departure], otherStops: []
                    )
                }
            }
        }
        return order.compactMap { groups[$0] }
            .sorted { lhs, rhs in
                if lhs.line != rhs.line { return lhs.line.localizedStandardCompare(rhs.line) == .orderedAscending }
                return (lhs.next?.time ?? .distantFuture) < (rhs.next?.time ?? .distantFuture)
            }
    }

    /// Abfahrten in der Nähe, deren Ziel oder Linie zur Eingabe passt.
    func destinationMatches(_ query: String, limit: Int = 12) -> [Departure] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 3 else { return [] }
        var seen = Set<String>()
        let now = Date().addingTimeInterval(-30)
        return nearbyStops.prefix(12)
            .flatMap { board(for: $0).departures }
            .filter { !boardPreferences.hidden.contains($0.boardMode) && $0.time > now && $0.destination.localizedCaseInsensitiveContains(text) }
            .sorted { $0.time < $1.time }
            .filter { seen.insert("\($0.canonicalLine)|\($0.destination)|\($0.stop.id)").inserted }
            .prefix(limit)
            .map { $0 }
    }

    /// Alle Linien, die an den Haltestellen in der Nähe fahren.
    var nearbyLines: [NearbyLine] {
        var seen = Set<String>()
        var result: [NearbyLine] = []
        for stop in nearbyStops.prefix(8) {
            for departure in board(for: stop).departures where !boardPreferences.hidden.contains(departure.boardMode) && seen.insert(departure.canonicalLine).inserted {
                result.append(NearbyLine(line: departure.line, mode: departure.mode))
            }
        }
        return result.sorted {
            if $0.mode.sortOrder != $1.mode.sortOrder { return $0.mode.sortOrder < $1.mode.sortOrder }
            return $0.line.localizedStandardCompare($1.line) == .orderedAscending
        }
    }

    /// Haltestellen-Suche mit Entfernung zum aktuellen Standort.
    func searchStops(_ query: String) async throws -> [Stop] {
        var stops = try await client.searchStops(query, limit: 25)
        if let point = location.point {
            for index in stops.indices {
                if let coordinate = stops[index].coordinate { stops[index].distance = point.distance(to: coordinate) }
            }
        }
        return stops
    }

    // MARK: Meldungen

    func loadMessages(force: Bool) async {
        if !force, let updated = messagesUpdatedAt, Date().timeIntervalSince(updated) < 15 * 60 { return }
        guard !messagesLoading else { return }
        messagesLoading = true
        defer { messagesLoading = false }
        do {
            let messages = try await client.serviceMessages()
            let now = Date()
            let current = messages.filter { ($0.validTo ?? .distantFuture) > now }
            var byLine: [String: [ServiceMessage]] = [:]
            var byCanonical: [String: [ServiceMessage]] = [:]
            var byStop: [String: [ServiceMessage]] = [:]
            for message in current {
                for key in Set(message.lineKeys) { byLine[key, default: []].append(message) }
                if message.lineKeys.isEmpty {
                    for line in Set(message.lines) { byCanonical[line, default: []].append(message) }
                }
                for stopID in Set(message.stopIDs.map(Self.globalStopID)) { byStop[stopID, default: []].append(message) }
            }
            messagesByLine = byLine
            messagesByCanonicalLine = byCanonical
            messagesByStop = byStop
            serviceMessages = current
            messagesUpdatedAt = now
        } catch {
            DebugLogger.shared.log("Messages error: \(error)")
        }
    }

    /// `de:05112:16078:1:2` → `de:05112:16078`.
    static func globalStopID(_ id: String) -> String {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count > 3 else { return id }
        return parts.prefix(3).joined(separator: ":")
    }

    func messages(for departure: Departure) -> [ServiceMessage] {
        var seen = Set<String>()
        var result: [ServiceMessage] = []
        let lineMessages = departure.lineKey.flatMap { messagesByLine[$0] } ?? messagesByCanonicalLine[departure.canonicalLine] ?? []
        let stopMessages = messagesByStop[Self.globalStopID(departure.stop.id)] ?? []
        for message in lineMessages + stopMessages where seen.insert(message.id).inserted {
            result.append(message)
        }
        return result
    }

    /// Meldungen zur Haltestelle selbst und (wichtige) zu Linien, die dort fahren.
    func messages(for stop: Stop) -> [ServiceMessage] {
        var seen = Set<String>()
        var result: [ServiceMessage] = []
        for message in messagesByStop[Self.globalStopID(stop.id)] ?? [] where seen.insert(message.id).inserted {
            result.append(message)
        }
        var lineKeys = Set<String>()
        for departure in board(for: stop).departures {
            if let key = departure.lineKey { lineKeys.insert(key) }
        }
        for key in lineKeys.sorted() {
            for message in messagesByLine[key] ?? [] where message.isHighPriority && seen.insert(message.id).inserted {
                result.append(message)
            }
        }
        return result
    }

    /// Meldungen, die für dich relevant sind: Haltestellen in der Nähe, deine Linien und Haltestellen.
    var relevantMessages: [ServiceMessage] {
        var seen = Set<String>()
        var result: [ServiceMessage] = []
        func add(_ messages: [ServiceMessage]?) {
            for message in messages ?? [] where seen.insert(message.id).inserted { result.append(message) }
        }
        for stop in myStops + Array(nearbyStops.prefix(6)) {
            add(messagesByStop[Self.globalStopID(stop.id)])
        }
        var keys = Set<String>()
        for stop in myStops + Array(nearbyStops.prefix(4)) {
            for departure in board(for: stop).departures { if let key = departure.lineKey { keys.insert(key) } }
        }
        if let key = checkIn?.departure.lineKey { keys.insert(key) }
        for key in keys.sorted() { add(messagesByLine[key]) }
        let order = ["veryHigh": 0, "high": 1, "normal": 2, "low": 3, "veryLow": 4]
        return result.sorted { (order[$0.priority ?? "normal"] ?? 2) < (order[$1.priority ?? "normal"] ?? 2) }
    }

    // MARK: Straßenverlauf

    func lineGeometry(for departure: Departure) async -> [[GeoPoint]] {
        guard let lineID = departure.lineID else { return [] }
        if let cached = geometryCache[lineID] { return cached }
        do {
            let segments = try await client.lineGeometry(lineID: lineID)
            geometryCache[lineID] = segments
            return segments
        } catch {
            DebugLogger.shared.log("Geometry \(lineID): \(error)")
            return []
        }
    }

    func streetRoute(for departure: Departure, route: [JourneyStop]) async -> StreetRoute? {
        guard route.count >= 2 else { return nil }
        let segments = await lineGeometry(for: departure)
        return StreetRoute.build(stops: route.map(\.coordinate), segments: segments)
    }
}
