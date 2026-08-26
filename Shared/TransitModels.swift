import Foundation

struct TransitCoordinate: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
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
        guard let platform, !platform.isEmpty else { return nil }
        return platform.rangeOfCharacter(from: .decimalDigits) == nil ? platform : "Gleis \(platform)"
    }

    var shareText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm"
        return "\(line) Richtung \(destination) · \(formatter.string(from: effectiveTime)) Uhr ab \(stop.displayName) · \(statusText)"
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

