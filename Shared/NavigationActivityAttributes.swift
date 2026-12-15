import ActivityKit
import Foundation

/// Live Activity / Dynamic Island für eine laufende Navigation.
struct NavigationActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            case walking
            case waiting
            case riding
            case transfer
            case arrived
            case problem
        }

        var phase: Phase
        /// SF Symbol der aktuellen Anweisung.
        var symbol: String
        /// Hauptanweisung („Links abbiegen“, „Aussteigen in 2 Halten“).
        var title: String
        /// Zusatz („Kölner Str. · 120 m“, „Bus 923 → Essen Hbf“).
        var subtitle: String
        var line: String?
        var mode: TransitMode?
        /// Zeitpunkt für den Countdown (Abfahrt, Ausstieg, Ankunft).
        var countdownTo: Date?
        var countdownLabel: String
        var arrival: Date
        var arrivalDelay: Int
        var progress: Double
        var distanceText: String?
        var alert: String?
        var updatedAt: Date
    }

    var destinationName: String
    var startedAt: Date
}

extension NavigationActivityAttributes.ContentState.Phase {
    var title: String {
        switch self {
        case .walking: "Zu Fuß"
        case .waiting: "Warten"
        case .riding: "Unterwegs"
        case .transfer: "Umsteigen"
        case .arrived: "Angekommen"
        case .problem: "Achtung"
        }
    }
}
