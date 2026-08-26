import ActivityKit
import Foundation

struct DepartureActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var estimatedDeparture: Date
        var plannedDeparture: Date
        var platform: String?
        var delayMinutes: Int
        var isCancelled: Bool
        var lastUpdated: Date
    }

    var departureID: String
    var line: String
    var destination: String
    var stopName: String
    var mode: TransitMode
}

