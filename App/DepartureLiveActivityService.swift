import ActivityKit
import Foundation
import Observation

enum LiveActivityServiceError: LocalizedError {
    case disabled

    var errorDescription: String? {
        "Live-Aktivitäten sind für Abfahrt ausgeschaltet. Aktiviere sie in den iOS-Einstellungen."
    }
}

@MainActor
@Observable
final class DepartureLiveActivityService {
    static let shared = DepartureLiveActivityService()

    private(set) var activeDepartureIDs: Set<String> = []

    init() {
        refreshState()
    }

    func refreshState() {
        activeDepartureIDs = Set(
            Activity<DepartureActivityAttributes>.activities.map(\.attributes.departureID)
        )
    }

    func startOrUpdate(_ departure: Departure) async throws {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw LiveActivityServiceError.disabled
        }
        let state = contentState(for: departure)
        let content = ActivityContent(
            state: state,
            staleDate: departure.effectiveTime.addingTimeInterval(15 * 60)
        )
        if let activity = Activity<DepartureActivityAttributes>.activities.first(where: {
            $0.attributes.departureID == departure.id
        }) {
            await activity.update(content)
            DebugLogger.shared.log("Live Activity updated for \(departure.id)")
        } else {
            let attributes = DepartureActivityAttributes(
                departureID: departure.id,
                line: departure.line,
                destination: departure.destination,
                stopName: departure.stop.displayName,
                mode: departure.mode
            )
            _ = try Activity.request(attributes: attributes, content: content, pushType: nil)
            DebugLogger.shared.log("Live Activity started for \(departure.id)")
        }
        refreshState()
    }

    func end(departureID: String) async {
        for activity in Activity<DepartureActivityAttributes>.activities where activity.attributes.departureID == departureID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        refreshState()
        DebugLogger.shared.log("Live Activity ended for \(departureID)")
    }

    func updateMatchingDepartures(_ departures: [Departure]) async {
        for activity in Activity<DepartureActivityAttributes>.activities {
            if let departure = departures.first(where: { $0.id == activity.attributes.departureID }) {
                let content = ActivityContent(
                    state: contentState(for: departure),
                    staleDate: departure.effectiveTime.addingTimeInterval(15 * 60)
                )
                await activity.update(content)
            } else if activity.content.state.estimatedDeparture < Date().addingTimeInterval(-15 * 60) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        refreshState()
    }

    private func contentState(for departure: Departure) -> DepartureActivityAttributes.ContentState {
        .init(
            estimatedDeparture: departure.effectiveTime,
            plannedDeparture: departure.plannedTime,
            platform: departure.platform,
            delayMinutes: departure.delayMinutes,
            isCancelled: departure.isCancelled,
            lastUpdated: .now
        )
    }
}

