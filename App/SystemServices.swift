import ActivityKit
import AlarmKit
import Foundation
import Observation

enum ServiceError: LocalizedError {
    case alarmDenied
    case tooSoon
    case liveActivitiesDisabled

    var errorDescription: String? {
        switch self {
        case .alarmDenied: "Wecker sind für Abfahrt nicht erlaubt. Du kannst sie in den iOS-Einstellungen aktivieren."
        case .tooSoon: "Dafür ist es schon zu spät – die Zeit ist gleich erreicht."
        case .liveActivitiesDisabled: "Live-Aktivitäten sind für Abfahrt ausgeschaltet. Aktiviere sie in den iOS-Einstellungen."
        }
    }
}

// MARK: - AlarmKit

@MainActor
enum AlarmService {
    static var isAuthorized: Bool { AlarmManager.shared.authorizationState == .authorized }

    /// Fragt einmalig nach der Wecker-Erlaubnis.
    static func authorize() async -> Bool {
        var state = AlarmManager.shared.authorizationState
        if state == .notDetermined {
            state = (try? await AlarmManager.shared.requestAuthorization()) ?? .denied
        }
        return state == .authorized
    }

    /// Plant einen Systemwecker. Liegt `fireDate` in der Vergangenheit, klingelt er sofort.
    /// Ohne AlarmKit-Erlaubnis wird eine zeitkritische Mitteilung als Ersatz geplant.
    @discardableResult
    static func schedule(
        title: String,
        alertTitle: String,
        subtitle: String,
        line: String,
        mode: TransitMode,
        eventDate: Date,
        fireDate: Date
    ) async throws -> UUID {
        let id = UUID()
        let seconds = max(1, fireDate.timeIntervalSinceNow)
        if await authorize() {
            let metadata = DepartureAlarmMetadata(line: line, title: title, subtitle: subtitle, eventDate: eventDate, mode: mode)
            _ = try await AlarmManager.shared.schedule(
                id: id,
                configuration: DepartureAlarmFactory.configuration(
                    id: id,
                    metadata: metadata,
                    alertTitle: alertTitle,
                    secondsUntilAlert: seconds
                )
            )
            DebugLogger.shared.log("Alarm \(id) for \(line) in \(Int(seconds)) s")
        } else {
            guard await NotificationService.requestAuthorization() else { throw ServiceError.alarmDenied }
            await NotificationService.schedule(
                id: "alarm-\(id.uuidString)",
                title: alertTitle,
                body: subtitle,
                at: fireDate,
                critical: true
            )
        }
        return id
    }

    static func cancel(_ id: UUID?) {
        guard let id else { return }
        try? AlarmManager.shared.cancel(id: id)
        NotificationService.cancel(ids: ["alarm-\(id.uuidString)"])
    }

    /// IDs aller Wecker, die AlarmKit gerade kennt.
    static var scheduledIDs: Set<UUID> {
        Set(((try? AlarmManager.shared.alarms) ?? []).map(\.id))
    }
}

// MARK: - Live Activity

@MainActor
enum LiveActivityService {
    static var activeIDs: Set<String> {
        Set(Activity<TripActivityAttributes>.activities.map(\.attributes.departureID))
    }

    static func start(departure: Departure, checkIn: CheckIn?, live: TripLive? = nil) async throws {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw ServiceError.liveActivitiesDisabled }
        // Immer nur eine Fahrt begleiten.
        for activity in Activity<TripActivityAttributes>.activities where activity.attributes.departureID != departure.id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let content = ActivityContent(
            state: state(departure: departure, checkIn: checkIn, live: live),
            staleDate: staleDate(departure: departure, checkIn: checkIn)
        )
        if let activity = Activity<TripActivityAttributes>.activities.first(where: { $0.attributes.departureID == departure.id }) {
            await activity.update(content)
        } else {
            let attributes = TripActivityAttributes(
                departureID: departure.id,
                line: departure.line,
                destination: departure.destination,
                boardingStop: departure.stop.name,
                mode: departure.mode
            )
            _ = try Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    static func update(departure: Departure, checkIn: CheckIn?, live: TripLive? = nil) async {
        for activity in Activity<TripActivityAttributes>.activities where activity.attributes.departureID == departure.id {
            await activity.update(ActivityContent(
                state: state(departure: departure, checkIn: checkIn, live: live),
                staleDate: staleDate(departure: departure, checkIn: checkIn)
            ))
        }
    }

    static func updateMatching(_ departures: [Departure]) async {
        for activity in Activity<TripActivityAttributes>.activities {
            guard !activity.content.state.isCheckedIn,
                  let departure = departures.first(where: { $0.id == activity.attributes.departureID }) else { continue }
            await activity.update(ActivityContent(
                state: state(departure: departure, checkIn: nil),
                staleDate: staleDate(departure: departure, checkIn: nil)
            ))
        }
    }

    static func end(_ departureID: String? = nil) async {
        for activity in Activity<TripActivityAttributes>.activities
        where departureID == nil || activity.attributes.departureID == departureID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    static func endExpired() async {
        for activity in Activity<TripActivityAttributes>.activities {
            let state = activity.content.state
            let end = state.targetTime ?? state.departureTime
            if end < Date().addingTimeInterval(-10 * 60) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private static func staleDate(departure: Departure, checkIn: CheckIn?) -> Date {
        (checkIn?.arrivalTime ?? departure.time).addingTimeInterval(15 * 60)
    }

    static func state(departure: Departure, checkIn: CheckIn?, live: TripLive? = nil) -> TripActivityAttributes.ContentState {
        var state = TripActivityAttributes.ContentState(
            departureTime: departure.time,
            plannedDepartureTime: departure.plannedTime,
            platform: departure.platformText,
            delayMinutes: departure.delayMinutes,
            isCancelled: departure.isCancelled,
            isCheckedIn: checkIn != nil,
            nextStopName: nil,
            nextStopTime: nil,
            targetStopName: nil,
            targetTime: nil,
            progress: 0,
            stopsRemaining: nil,
            updatedAt: .now
        )
        if let checkIn, !checkIn.route.isEmpty {
            let progress = TripProgress.compute(route: checkIn.route)
            let start = checkIn.boardingIndex
            let target = checkIn.targetIndex
            if let next = progress.nextIndex, next <= target, next > start {
                state.nextStopName = checkIn.route[next].name
                state.nextStopTime = checkIn.route[next].arrival
                state.stopsRemaining = target - next + 1
            }
            state.targetStopName = checkIn.targetStop?.name
            state.targetTime = checkIn.arrivalTime
            state.progress = progress.overall(from: start, to: target)

            // GPS-Daten haben Vorrang vor dem Fahrplan.
            if let live, live.phase == .riding {
                if let next = live.nextIndex, checkIn.route.indices.contains(next), next <= target {
                    state.nextStopName = checkIn.route[next].name
                    state.nextStopTime = live.nextStopETA ?? checkIn.route[next].arrival
                    state.stopsRemaining = target - next + 1
                }
                if let eta = live.targetETA { state.targetTime = eta }
                if let fraction = live.progress { state.progress = fraction }
            }
        }
        return state
    }
}
