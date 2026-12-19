import Foundation

struct SectionSign: Codable, Equatable {
    let track: String
    let section: String
    let point: GeoPoint
}

struct StationLayout: Decodable {
    struct Edge: Decodable {
        let track: String
        let points: [GeoPoint]
    }
    let edges: [Edge]
    let signs: [SectionSign]

    static let all: [String: StationLayout] = {
        guard let url = Bundle.main.url(forResource: "Platforms", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: StationLayout].self, from: data)) ?? [:]
    }()
}

struct PlatformMatch: Equatable {
    let label: String
    let rail: Bool
    let distance: Double
    let accuracy: Double
    let isConfident: Bool
    let alternative: String?
    let section: String?
    var personal: PersonalPlatform.Kind? = nil

    func matches(_ departure: Departure) -> Bool {
        guard let platform = departure.platform, departure.mode.usesTrack == rail else { return false }
        if personal == .bus && departure.mode != .bus && departure.mode != .replacementBus { return false }
        let normalized = PlatformLocator.label(platform.label, rail: rail)
        return personal == nil ? normalized == label : PersonalPlatform.clean(normalized) == label || PersonalPlatform.clean(platform.label) == label
    }

    var title: String {
        if let personal { return personal.rawValue + " " + label + " · eigener Punkt" }
        let word = rail ? "Gleis" : "Steig"
        if let alternative { return "\(word) \(label) oder \(alternative)" }
        return (isConfident ? "" : "Vermutlich ") + word + " " + label
    }
}

enum PlatformLocator {
    struct Sample {
        let point: GeoPoint
        let accuracy: Double
        let date: Date
    }

    static func label(_ raw: String, rail: Bool) -> String {
        guard rail else { return raw }
        let digits = raw.prefix(while: { $0.isNumber })
        return digits.isEmpty ? raw : String(digits)
    }

    private struct Key: Hashable {
        let name: String
        let rail: Bool
    }

    static func locate(samples: [Sample], departures: [Departure], layout: StationLayout?,
                       personal: [SectionSign], now: Date = .now) -> PlatformMatch? {
        guard let latest = samples.last, latest.accuracy > 0, latest.accuracy <= 25,
              (0...25).contains(now.timeIntervalSince(latest.date)) else { return nil }
        // Kurzes Zeitfenster, kein Nachziehen beim Gehen. Ein Ausreißer kann
        // allein keine hohe Sicherheit erzeugen.
        let fixes = samples.suffix(6).filter {
            (0...9).contains(latest.date.timeIntervalSince($0.date)) && $0.accuracy > 0 &&
            $0.accuracy <= min(25, latest.accuracy * 2) && latest.point.distance(to: $0.point) <= 10
        }
        var lat = 0.0, lon = 0.0, sum = 0.0
        for fix in fixes {
            let weight = 1 / (max(3, fix.accuracy) * (1 + latest.date.timeIntervalSince(fix.date) / 4))
            lat += fix.point.latitude * weight
            lon += fix.point.longitude * weight
            sum += weight
        }
        guard sum > 0 else { return nil }
        let point = GeoPoint(latitude: lat / sum, longitude: lon / sum)
        let accuracy = max(latest.accuracy, point.distance(to: latest.point))
        var distances: [Key: Double] = [:]
        var mapped = Set<String>()
        for edge in layout?.edges ?? [] {
            guard let projection = RoutePath(edge.points).project(point) else { continue }
            let key = Key(name: edge.track, rail: true)
            mapped.insert(edge.track)
            distances[key] = min(distances[key] ?? .infinity, projection.offset)
        }
        for d in departures {
            guard let platform = d.platform, let coordinate = platform.coordinate, coordinate.isValid else { continue }
            let rail = d.mode.usesTrack
            let name = label(platform.label, rail: rail)
            if rail && mapped.contains(name) { continue }
            let key = Key(name: name, rail: rail)
            distances[key] = min(distances[key] ?? .infinity, point.distance(to: coordinate))
        }
        let signs = personal + (layout?.signs ?? []).filter { sign in
            !personal.contains { $0.track == sign.track && $0.section == sign.section }
        }
        for sign in signs where !mapped.contains(sign.track) {
            let key = Key(name: sign.track, rail: true)
            distances[key] = min(distances[key] ?? .infinity, point.distance(to: sign.point))
        }
        let ranked = distances.sorted {
            if $0.value != $1.value { return $0.value < $1.value }
            if $0.key.rail != $1.key.rail { return $0.key.rail }
            return $0.key.name < $1.key.name
        }
        guard let best = ranked.first, best.value <= (best.key.rail ? 15 : 25) else { return nil }
        let margin = ranked.count > 1 ? ranked[1].value - best.value : Double.infinity
        let ambiguous = margin < max(4, accuracy * 1.25)
        if ambiguous && (ranked[1].key.rail != best.key.rail ||
            (ranked.count > 2 && ranked[2].value - best.value < max(4, accuracy))) { return nil }
        let other = ambiguous ? ranked[1].key.name : nil
        let stable = fixes.count > 1 && latest.date.timeIntervalSince(fixes.first?.date ?? latest.date) >= 1
        let confident = stable && !ambiguous && accuracy <= (best.key.rail ? 8 : 14)
            && best.value <= (best.key.rail ? 6 : 12) && margin >= max(5, accuracy * 1.6)
            && (!best.key.rail || mapped.contains(best.key.name) || ranked.count > 1)
        func nearbySign(_ track: String) -> String? {
            guard accuracy <= 12 else { return nil }
            let candidates = signs.filter { $0.track == track }.map { ($0.section, point.distance(to: $0.point)) }
                .sorted { $0.1 < $1.1 }
            guard let first = candidates.first, first.1 + accuracy <= 22 else { return nil }
            if let second = candidates.first(where: { $0.0 != first.0 }), second.1 - first.1 < 2 * accuracy { return nil }
            return first.0
        }
        var section = best.key.rail ? nearbySign(best.key.name) : nil
        if let other, nearbySign(other) != section { section = nil }
        return PlatformMatch(label: best.key.name, rail: best.key.rail, distance: best.value,
                             accuracy: accuracy, isConfident: confident, alternative: other, section: section)
    }
}
