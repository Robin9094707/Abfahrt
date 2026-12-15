import ActivityKit
import Foundation

/// Live Activity für eine verfolgte Abfahrt bzw. eine eingecheckte Fahrt.
struct TripActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var departureTime: Date
        var plannedDepartureTime: Date
        var platform: String?
        var delayMinutes: Int
        var isCancelled: Bool
        var isCheckedIn: Bool
        var nextStopName: String?
        var nextStopTime: Date?
        var targetStopName: String?
        var targetTime: Date?
        var progress: Double
        var stopsRemaining: Int?
        var updatedAt: Date
    }

    var departureID: String
    var line: String
    var destination: String
    var boardingStop: String
    var mode: TransitMode
}

extension TripActivityAttributes.ContentState {
    /// Fährt das Fahrzeug bereits (Countdown dann zur Ankunft)?
    var isRiding: Bool {
        isCheckedIn && departureTime <= .now
    }
}
