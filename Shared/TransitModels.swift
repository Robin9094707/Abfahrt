import Foundation

struct TransitCoordinate: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    /// EFA RapidJSON liefert Koordinatenarrays als `[Breite, Länge]`, während
    /// Koordinaten-Requestparameter dem Schema `x:y` (Länge:Breite) folgen.
    /// Manche EFA-Installationen weichen davon ab. Die Plausibilitätswertung
    /// verhindert deshalb auch bei einem anderen Backend vertauschte Marker.
    static func normalized(
        first rawFirst: Double,
        second rawSecond: Double,
        preferFirstAsLatitude: Bool
    ) -> TransitCoordinate? {
        let first = scaledCoordinate(rawFirst)
        let second = scaledCoordinate(rawSecond)
        let firstAsLatitude = TransitCoordinate(latitude: first, longitude: second)
        let secondAsLatitude = TransitCoordinate(latitude: second, longitude: first)

        let firstScore = plausibilityScore(firstAsLatitude)
        let secondScore = plausibilityScore(secondAsLatitude)
        if firstScore == secondScore {
            let preferred = preferFirstAsLatitude ? firstAsLatitude : secondAsLatitude
            return preferred.isValid ? preferred : nil
        }
        let best = firstScore > secondScore ? firstAsLatitude : secondAsLatitude
        return best.isValid ? best : nil
    }

    private static func scaledCoordinate(_ value: Double) -> Double {
        guard abs(value) > 180 else { return value }
        for divisor in [1_000_000.0, 100_000.0, 10_000.0] {
            let candidate = value / divisor
            if abs(candidate) <= 180 { return candidate }
        }
        return value
    }

    private static func plausibilityScore(_ coordinate: TransitCoordinate) -> Int {
        guard coordinate.isValid else { return -1 }
        var score = 0
        if (34...72).contains(coordinate.latitude), (-15...35).contains(coordinate.longitude) { score += 1 }
        if (47...56).contains(coordinate.latitude), (4...17).contains(coordinate.longitude) { score += 2 }
        if (50...53).contains(coordinate.latitude), (5.5...10).contains(coordinate.longitude) { score += 4 }
        return score
    }
}

enum TransitMode: String, Codable, CaseIterable, Hashable, Sendable {
    case train
    case regionalTrain
    case sBahn
    case uBahn
    case tram
    case bus
    case ferry
    case taxi
    case unknown

    var title: String {
        switch self {
        case .train: "Fernzug"
        case .regionalTrain: "Regionalzug"
        case .sBahn: "S-Bahn"
        case .uBahn: "U-Bahn"
        case .tram: "Straßenbahn"
        case .bus: "Bus"
        case .ferry: "Fähre"
        case .taxi: "TaxiBus"
        case .unknown: "ÖPNV"
        }
    }

    var symbol: String {
        switch self {
        case .train, .regionalTrain: "train.side.front.car"
        case .sBahn: "s.circle.fill"
        case .uBahn: "u.circle.fill"
        case .tram: "tram.fill"
        case .bus: "bus.fill"
        case .ferry: "ferry.fill"
        case .taxi: "car.side.fill"
        case .unknown: "arrow.trianglehead.branch"
        }
    }

    var usesRailwayPlatform: Bool {
        switch self {
        case .train, .regionalTrain, .sBahn: true
        default: false
        }
    }
}

struct TransitStop: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var locality: String?
    var coordinate: TransitCoordinate?
    var distanceMeters: Double?
    var productModes: [TransitMode]

    init(
        id: String,
        name: String,
        locality: String? = nil,
        coordinate: TransitCoordinate? = nil,
        distanceMeters: Double? = nil,
        productModes: [TransitMode] = []
    ) {
        self.id = id
        self.name = name
        self.locality = locality
        self.coordinate = coordinate
        self.distanceMeters = distanceMeters
        self.productModes = productModes
    }

    var displayName: String {
        guard let locality, !locality.isEmpty, !name.localizedCaseInsensitiveContains(locality) else {
            return name
        }
        return "\(locality) · \(name)"
    }

    var shortDistance: String? {
        guard let distanceMeters else { return nil }
        if distanceMeters < 1_000 {
            return "\(Int(distanceMeters.rounded())) m"
        }
        return String(format: "%.1f km", distanceMeters / 1_000)
    }

    var normalizedCoordinateOrder: TransitStop {
        guard let coordinate,
              let normalized = TransitCoordinate.normalized(
                first: coordinate.latitude,
                second: coordinate.longitude,
                preferFirstAsLatitude: true
              ) else { return self }
        var copy = self
        copy.coordinate = normalized
        return copy
    }
}

struct JourneyStop: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var coordinate: TransitCoordinate?
    var plannedArrival: Date?
    var estimatedArrival: Date?
    var plannedDeparture: Date?
    var estimatedDeparture: Date?
    var platform: String?
    var isCancelled: Bool

    var effectiveTime: Date? {
        estimatedArrival ?? plannedArrival ?? estimatedDeparture ?? plannedDeparture
    }

    var plannedTime: Date? {
        plannedArrival ?? plannedDeparture
    }

    var estimatedTime: Date? {
        estimatedArrival ?? estimatedDeparture
    }

    var delayMinutes: Int? {
        guard let plannedTime, let estimatedTime else { return nil }
        return Int((estimatedTime.timeIntervalSince(plannedTime) / 60).rounded())
    }
}

struct ServiceMessage: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var title: String
    var detail: String?
    var isWarning: Bool
}

struct Departure: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var stop: TransitStop
    var line: String
    var lineName: String?
    var destination: String
    var mode: TransitMode
    var plannedTime: Date
    var estimatedTime: Date?
    var platform: String?
    var plannedPlatform: String?
    var operatorName: String?
    var isRealtime: Bool
    var isCancelled: Bool
    var route: [JourneyStop]
    var messages: [ServiceMessage]
    var serviceLineID: String? = nil
    var serviceStopID: String? = nil
    var tripCode: String? = nil
    var origin: String? = nil
    var trainNumber: String? = nil
    var occupancy: String? = nil

    var effectiveTime: Date { estimatedTime ?? plannedTime }
    var delaySeconds: TimeInterval { effectiveTime.timeIntervalSince(plannedTime) }
    var delayMinutes: Int { Int((delaySeconds / 60).rounded()) }

    var statusText: String {
        if isCancelled { return "Fällt aus" }
        if !isRealtime { return "Fahrplan" }
        if delayMinutes > 0 { return "+\(delayMinutes) Min"
        }
        if delayMinutes < 0 { return "\(delayMinutes) Min" }
        return "Pünktlich"
    }

    var platformText: String? {
        formattedPlatform(platform)
    }

    var plannedPlatformText: String? {
        formattedPlatform(plannedPlatform)
    }

    var hasPlatformChange: Bool {
        guard let current = normalizedPlatformValue(platform),
              let planned = normalizedPlatformValue(plannedPlatform) else { return false }
        return current.localizedCaseInsensitiveCompare(planned) != .orderedSame
    }

    var timingDetailText: String {
        if isCancelled { return "Diese Fahrt fällt aus" }
        if isRealtime, effectiveTime != plannedTime {
            return "Plan \(plannedTime.abfahrtClock) · Live \(effectiveTime.abfahrtClock)"
        }
        return isRealtime ? "Live bestätigt · \(effectiveTime.abfahrtClock)" : "Fahrplan · \(plannedTime.abfahrtClock)"
    }

    var occupancyText: String? {
        guard let occupancy else { return nil }
        switch occupancy.uppercased() {
        case "LOW", "MANY_SEATS", "EMPTY": return "Viele Plätze"
        case "MEDIUM", "FEW_SEATS": return "Wenige Plätze"
        case "HIGH", "STANDING_ONLY": return "Hohe Auslastung"
        case "FULL", "NOT_ACCEPTING_PASSENGERS": return "Voll"
        default: return occupancy.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    var shareText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm"
        return "\(line) Richtung \(destination) · \(formatter.string(from: effectiveTime)) Uhr ab \(stop.displayName) · \(statusText)"
    }

    private func formattedPlatform(_ value: String?) -> String? {
        guard let normalized = normalizedPlatformValue(value) else { return nil }
        let lower = normalized.lowercased()
        if lower.hasPrefix("gleis") || lower.hasPrefix("steig") || lower.hasPrefix("bussteig") {
            return normalized
        }
        return "\(mode.usesRailwayPlatform ? "Gleis" : "Steig") \(normalized)"
    }

    private func normalizedPlatformValue(_ value: String?) -> String? {
        guard var value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if value.lowercased().hasPrefix("gl.") {
            value = String(value.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        return value
    }
}

private extension Date {
    var abfahrtClock: String {
        formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

struct TransitLine: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var number: String
    var name: String
    var destination: String?
    var mode: TransitMode
    var operatorName: String?
}

struct WidgetBoardSnapshot: Codable, Hashable, Sendable {
    var stop: TransitStop
    var departures: [Departure]
    var updatedAt: Date
    var sourceLabel: String
}

struct DepartureReminder: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var departureID: String
    var line: String
    var destination: String
    var stopName: String
    var fireDate: Date
    var departureDate: Date
    var createdAt: Date
}

struct AppSettings: Codable, Hashable, Sendable {
    var apiBaseURL = "https://openservice-test.vrr.de/openservice"
    var nearbyRadius = 750.0
    var refreshInterval = 30
    var defaultReminderLeadMinutes = 5
    var maxDepartures = 40
    var hapticsEnabled = true
    var showMapByDefault = false
    var hasCompletedOnboarding = false

    static let standard = AppSettings()
}

enum AppTab: String, Codable, Hashable, Sendable {
    case nearby
    case search
    case favorites
    case settings
}
