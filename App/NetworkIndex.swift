import Foundation

/// Nur Zuordnung von Linien zu Halten. Zeiten und Ausfälle kommen immer von EFA.
struct NetworkIndex: Decodable, Sendable {
    let stations: [String: String]
    let lines: [String: [String]]
    let numbers: [String: [String]]

    static let shared: NetworkIndex? = {
        guard let url = Bundle.main.url(forResource: "VRRIndex", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()

    static func key(_ text: String) -> String {
        Departure.canonical(String(text.prefix { $0 != "(" })).uppercased()
    }

    func stops(for query: String) -> [Stop] {
        let key = Self.key(query)
        let digits = String(key.drop(while: { $0.isLetter }))
        var ids = lines[key] ?? []
        if key == digits || key.hasPrefix("RE") || key.hasPrefix("RB") || key.hasPrefix("S") {
            for line in numbers[digits] ?? [] where key == digits || line.prefix(while: { $0.isLetter }) == key.prefix(while: { $0.isLetter }) {
                ids += lines[line] ?? []
            }
        }
        // Fernverkehr ist im Verbundfahrplan nicht durchgängig enthalten.
        if ["ICE", "IC", "EC"].contains(String(key.prefix(while: { $0.isLetter }))) {
            ids += ["de:05112:16032", "de:05111:18235", "de:05113:9289", "de:05911:5194",
                    "de:05913:131", "de:05119:14022", "de:05124:11376", "de:05914:2007",
                    "de:05513:5613", "de:05114:21002", "de:05116:23007"]
        }
        var seen = Set<String>()
        return ids.compactMap { id in
            guard seen.insert(id).inserted, let name = stations[id] else { return nil }
            return Stop(id: id, name: name)
        }
    }

    static func matches(_ departure: Departure, query: String) -> Bool {
        let wanted = key(query)
        let line = key(departure.line)
        if wanted == line { return true }
        guard let number = departure.trainNumber else { return false }
        return wanted == number || wanted == (departure.trainType ?? "").uppercased() + number
    }
}
