import Foundation

struct RideFix: Sendable {
    let point: GeoPoint
    let time: Date
    let accuracy: Double
}

struct RideCandidate: Sendable {
    let departure: Departure
    let route: [JourneyStop]
    let street: StreetRoute
    var key: String {
        guard let line = departure.lineID, let code = departure.tripCode else { return departure.id }
        return line + "|" + code
    }
}

struct RideHit: Identifiable, Sendable {
    var id: String { trip.key }
    let trip: RideCandidate
    let segment: Int
    let score: Double
    let offset: Double
    let strong: Bool
}

enum RideRecognition {
    static func movement(_ fixes: [RideFix]) -> Bool {
        guard fixes.count >= 4, let first = fixes.first, let last = fixes.last else { return false }
        let seconds = last.time.timeIntervalSince(first.time)
        let distance = first.point.distance(to: last.point)
        return seconds >= 6 && distance >= max(55, 2 * (first.accuracy + last.accuracy))
            && distance / seconds > 2.8 && distance / seconds < 110
    }

    static func evaluate(_ trip: RideCandidate, fixes: [RideFix], now: Date) -> RideHit? {
        guard movement(fixes), let first = fixes.first, let last = fixes.last,
              (0...5).contains(now.timeIntervalSince(last.time)), !trip.departure.isCancelled,
              trip.route.count == trip.street.stopAlong.count else { return nil }
        let route = trip.route
        let street = trip.street
        let seconds = last.time.timeIntervalSince(first.time)
        let travel = first.point.distance(to: last.point)
        var best: RideHit?
        for i in route.indices.dropLast() {
            let from = route[i], to = route[i+1]
            guard !from.isCancelled, !to.isCancelled, let start = from.departure,
                  let end = to.arrival, end > start, start <= now.addingTimeInterval(100),
                  end >= now.addingTimeInterval(-140), street.legs[i].count >= 2 else { continue }
            let a = street.stopAlong[i], b = street.stopAlong[i+1]
            guard b > a, let current = street.path.project(last.point, within: a...b),
                  current.offset <= max(45, last.accuracy * 2) else { continue }
            let range = max(0, current.along - travel * 2 - 150)...current.along
            var previous: Double?
            var backwards = 0.0, sum = 0.0, worst = 0.0, initial = 0.0
            for (number, fix) in fixes.enumerated() {
                guard let p = street.path.project(fix.point, within: range) else { return nil }
                if number == 0 { initial = p.along }
                if let previous { backwards += max(0, previous - p.along - 5) }
                previous = p.along
                worst = max(worst, p.offset)
                sum += p.offset
            }
            let gain = current.along - initial
            let mean = sum / Double(fixes.count)
            guard gain > travel * 0.65, gain <= travel * 2 + 50, backwards < 45,
                  mean < 45, worst < 95 else { continue }
            let expected = start.addingTimeInterval(end.timeIntervalSince(start) * ((current.along - a) / (b - a)))
            let error = abs(expected.timeIntervalSince(last.time))
            guard error <= (trip.departure.isRealtime ? 135 : 200) else { continue }
            let score = mean + 0.32 * error + backwards + (trip.departure.isRealtime ? 0 : 9)
            let strong = trip.departure.isRealtime && street.legs[i].count > 2 &&
                fixes.count >= 12 && seconds >= 24 && gain > 170 && gain / seconds > 4 &&
                mean < 17 && worst < 36 && error < 45 && backwards < 12 &&
                fixes.allSatisfy { $0.accuracy <= 23 } && end.timeIntervalSince(last.time) > 5
            if score < (best?.score ?? .infinity) {
                best = RideHit(trip: trip, segment: i, score: score, offset: mean, strong: strong)
            }
        }
        return best
    }

    static func decisive(_ hits: [RideHit]) -> Bool {
        guard let first = hits.first, first.strong else { return false }
        return hits.dropFirst().allSatisfy { $0.score - first.score >= 24 && !$0.strong }
    }
}

/// Der Index dient nur zur Auswahl der abzufragenden Abfahrtstafeln.
struct ScanNetwork: Decodable, Sendable {
    let ids: [String]
    let points: [[Double]]
    let links: [[Int]]
    static let shared: Self? = {
        guard let url = Bundle.main.url(forResource: "Corridors", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()

    struct Query: Sendable {
        let stop: Stop
        let expected: Date
        let rail: Bool
        let cost: Double
    }

    func queries(_ first: RideFix, _ last: RideFix, names: [String: String]) -> [Query] {
        let scale = 111320 * cos(last.point.latitude * .pi / 180)
        let dx = (last.point.longitude - first.point.longitude) * scale
        let dy = (last.point.latitude - first.point.latitude) * 111320
        let length = hypot(dx, dy)
        guard length > 0 else { return [] }
        var best: [Int: Query] = [:]
        for link in links {
            let i = link[0], j = link[1], rail = link[2] == 1
            let x = (points[i][1] - last.point.longitude) * scale
            let y = (points[i][0] - last.point.latitude) * 111320
            if abs(x) > (rail ? 40000 : 4500) || abs(y) > (rail ? 40000 : 4500) { continue }
            let u = (points[j][1] - points[i][1]) * scale
            let v = (points[j][0] - points[i][0]) * 111320
            let distance = hypot(u, v)
            guard distance > 30 else { continue }
            let cosine = (dx * u + dy * v) / (length * distance)
            let fraction = -(x * u + y * v) / (distance * distance)
            guard cosine > 0.25, fraction >= -0.08, fraction <= 1.15 else { continue }
            let offset = hypot(x + fraction * u, y + fraction * v)
            let limit = min(rail ? 2600.0 : 480.0, max(120, distance * 0.24))
            guard offset < limit, let name = names[ids[i]] else { continue }
            let cost = offset / limit + (1 - cosine) * 0.8
            if cost >= (best[i]?.cost ?? .infinity) { continue }
            let stop = Stop(id: ids[i], name: name, coordinate: GeoPoint(latitude: points[i][0], longitude: points[i][1]))
            let expected = last.time.addingTimeInterval(-max(0, fraction) * Double(link[3]))
            best[i] = Query(stop: stop, expected: expected, rail: rail, cost: cost)
        }
        let sorted = best.values.sorted { $0.cost < $1.cost }
        var selected = Array(sorted.filter(\.rail).prefix(2))
        for query in sorted where selected.count < 6 && !selected.contains(where: { $0.stop.id == query.stop.id }) {
            selected.append(query)
        }
        return selected
    }
}

struct RidePool: Sendable {
    var trips: [RideCandidate] = []
    var complete = true
    var error: String?

    static func load(first: RideFix, last: RideFix) async -> Self {
        guard let network = ScanNetwork.shared, let names = NetworkIndex.shared?.stations else {
            return Self(error: "Das Streckenverzeichnis fehlt.")
        }
        let queries = network.queries(first, last, names: names)
        guard !queries.isEmpty else { return Self(error: "Keine passende Strecke in deiner Fahrtrichtung gefunden.") }
        let client = VRRClient(timeout: 5)
        var results: [(Departure, Double)] = []
        var pool = Self()
        await withTaskGroup(of: [(Departure, Double)]?.self) { group in
            for query in queries {
                group.addTask {
                    let when = query.expected.addingTimeInterval(query.rail ? -240 : -150)
                    guard let board = try? await client.departures(for: query.stop, limit: 80, at: when) else { return nil }
                    return board.compactMap { d in
                        let delta = abs(d.time.timeIntervalSince(query.expected))
                        guard !d.isCancelled, d.tripCode != nil, d.lineID != nil, d.numericStopID != nil,
                              d.time <= last.time.addingTimeInterval(30), delta < (d.mode.usesTrack ? 250 : 155) else { return nil }
                        return (d, delta + query.cost * 90 + (d.mode.usesTrack == query.rail ? 0 : 45))
                    }
                }
            }
            for await batch in group {
                if let batch { results += batch } else { pool.complete = false }
            }
        }
        var seen = Set<String>()
        let departures = results.sorted { $0.1 < $1.1 }.map(\.0).filter {
            seen.insert(($0.lineID ?? "") + "|" + ($0.tripCode ?? "")).inserted
        }
        if departures.count > 16 { pool.complete = false }
        let shortlist = Array(departures.prefix(16))
        var segments: [String: [[GeoPoint]]] = [:]
        for start in stride(from: 0, to: shortlist.count, by: 4) {
            guard !Task.isCancelled else { return Self() }
            let chunk = Array(shortlist.dropFirst(start).prefix(4))
            let missing = Set(chunk.compactMap(\.lineID)).filter { segments[$0] == nil }
            await withTaskGroup(of: (String, [[GeoPoint]]).self) { group in
                for id in missing {
                    group.addTask { (id, (try? await client.lineGeometry(lineID: id)) ?? []) }
                }
                for await (id, lines) in group { segments[id] = lines }
            }
            let geometry = segments
            await withTaskGroup(of: RideCandidate?.self) { group in
                for d in chunk {
                    group.addTask {
                        guard !Task.isCancelled, let route = try? await client.route(for: d),
                              let street = StreetRoute.build(stops: route.map(\.coordinate), segments: geometry[d.lineID ?? ""] ?? [])
                        else { return nil }
                        return RideCandidate(departure: d, route: route, street: street)
                    }
                }
                for await candidate in group {
                    if let candidate { pool.trips.append(candidate) } else { pool.complete = false }
                }
            }
        }
        if pool.trips.isEmpty {
            pool.error = pool.complete ? "Keine passenden Fahrten im abgefragten Zeitraum." : "VRR-Fahrtdaten konnten nicht vollständig geladen werden."
        }
        return pool
    }
}
