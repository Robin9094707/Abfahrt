import Foundation

enum BoardMode: String, CaseIterable, Identifiable, Codable {
    case ice, intercity, regional, suburban, metro, tram, bus, express, replacement, demand, ferry, other
    var id: String { rawValue }
    var mode: TransitMode {
        switch self {
        case .ice, .intercity: .longDistance
        case .regional: .regionalTrain
        case .suburban: .sBahn
        case .metro: .uBahn
        case .tram: .tram
        case .bus, .express: .bus
        case .replacement: .replacementBus
        case .demand: .onDemand
        case .ferry: .ferry
        case .other: .other
        }
    }

    var title: String {
        switch self {
        case .ice: "ICE"
        case .intercity: "IC, EC und weitere Fernzüge"
        case .regional: "Regionalzüge · RE / RB"
        case .express: "Schnellbus · SB"
        case .other: "Sonstige"
        default: mode.title
        }
    }

    static func classify(_ mode: TransitMode, line: String, type: String?, name: String?) -> BoardMode {
        if mode == .longDistance {
            let ice = [type, line, name].compactMap { $0 }.map(Departure.canonical)
                .contains { $0.hasPrefix("ice") || $0.hasPrefix("intercityexpress") }
            return ice ? .ice : .intercity
        }
        if mode == .bus, Departure.canonical(line).hasPrefix("sb") { return .express }
        return allCases.first { $0.mode == mode } ?? .other
    }
}

extension Departure {
    var boardMode: BoardMode {
        .classify(mode, line: line, type: trainType, name: trainName ?? lineName)
    }
}

struct PersonalPlatform: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case rail = "Gleis"
        case bus = "Bussteig"
        case other = "Steig"
    }
    let id: UUID
    let station: String
    let stationName: String
    let label: String
    let kind: Kind
    let point: GeoPoint

    static func clean(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: #"(?i)^\s*(gleis|bussteig|steig|bstg\.?|gl\.?)\s*"#,
                                                with: "", options: .regularExpression)
        return String(cleaned.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().prefix(12))
    }

    static func closest(_ marks: [Self], at point: GeoPoint, accuracy: Double) -> Self? {
        guard accuracy > 0, accuracy <= 16 else { return nil }
        let sorted = marks.map { ($0, point.distance(to: $0.point)) }.sorted { $0.1 < $1.1 }
        guard let best = sorted.first, best.1 <= min(14, max(6, accuracy)) else { return nil }
        if let other = sorted.dropFirst().first, other.1 - best.1 < max(3, accuracy * 0.8) { return nil }
        return best.0
    }
}

struct BoardPreferences: Codable {
    var hidden: Set<BoardMode> = []
    var marks: [PersonalPlatform] = []
    var automatic = false
    static let key = "board.preferences.1"

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
