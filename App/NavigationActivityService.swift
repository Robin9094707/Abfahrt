import ActivityKit
import Foundation

/// Live-Aktivität (Sperrbildschirm & Dynamic Island) für die Navigation.
@MainActor
enum NavigationActivityService {
    static var isRunning: Bool { !Activity<NavigationActivityAttributes>.activities.isEmpty }

    static func start(session: NavigationSession, state: NavState?, problems: [NavProblem]) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(
            state: contentState(session: session, state: state, problems: problems, guide: nil),
            staleDate: staleDate(session)
        )
        if let activity = Activity<NavigationActivityAttributes>.activities.first {
            await activity.update(content)
            return
        }
        // Eine Navigation ersetzt eine einfache Fahrt-Live-Aktivität.
        await LiveActivityService.end()
        do {
            _ = try Activity.request(
                attributes: NavigationActivityAttributes(destinationName: session.destination.name, startedAt: session.startedAt),
                content: content,
                pushType: nil
            )
        } catch {
            DebugLogger.shared.log("Navigation activity error: \(error)")
        }
    }

    static func update(session: NavigationSession, state: NavState?, problems: [NavProblem], guide: WalkGuide?) async {
        guard let activity = Activity<NavigationActivityAttributes>.activities.first else {
            await start(session: session, state: state, problems: problems)
            return
        }
        let content = ActivityContent(
            state: contentState(session: session, state: state, problems: problems, guide: guide),
            staleDate: staleDate(session)
        )
        await activity.update(content)
    }

    static func end() async {
        for activity in Activity<NavigationActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func staleDate(_ session: NavigationSession) -> Date {
        (session.journey.arrival ?? .now).addingTimeInterval(20 * 60)
    }

    static func contentState(session: NavigationSession, state: NavState?, problems: [NavProblem], guide: WalkGuide?) -> NavigationActivityAttributes.ContentState {
        let journey = session.journey
        let arrival = state?.arrivalETA ?? journey.arrival ?? .now
        let delay = journey.plannedArrival.map { Int((arrival.timeIntervalSince($0) / 60).rounded()) } ?? 0
        var content = NavigationActivityAttributes.ContentState(
            phase: .walking,
            symbol: "figure.walk",
            title: "Unterwegs",
            subtitle: journey.destinationName,
            line: nil,
            mode: nil,
            countdownTo: arrival,
            countdownLabel: "Ankunft",
            arrival: arrival,
            arrivalDelay: delay,
            progress: state?.progress ?? 0,
            distanceText: nil,
            alert: problems.first(where: \.isSevere)?.title ?? problems.first?.title,
            updatedAt: .now
        )
        guard let state, let leg = journey.legs[safe: state.legIndex], state.phase != .arrived else {
            content.phase = .arrived
            content.symbol = "flag.checkered"
            content.title = "Angekommen"
            content.subtitle = session.destination.name
            content.countdownTo = nil
            content.progress = 1
            return content
        }
        switch state.phase {
        case .walking:
            let next = journey.legs[safe: state.legIndex + 1]
            content.phase = next.map { !$0.isWalk } == true && state.legIndex > 0 ? .transfer : .walking
            if let leaveAt = state.leaveAt, leaveAt > Date().addingTimeInterval(60), state.legProgress < 0.1 {
                content.symbol = "figure.walk.departure"
                content.title = "Losgehen um \(Formatting.clock(leaveAt))"
            } else if let guide, guide.legIndex == state.legIndex, let index = state.nextInstruction, guide.instructions.indices.contains(index) {
                let instruction = guide.instructions[index]
                content.symbol = instruction.symbol
                content.title = instruction.text
            } else {
                content.symbol = "figure.walk"
                content.title = "Zu Fuß zu \(leg.destination.name)"
            }
            if let distance = state.instructionDistance { content.distanceText = DistanceText.short(distance) }
            if let leaveAt = state.leaveAt, leaveAt > Date().addingTimeInterval(60), state.legProgress < 0.1 {
                content.line = next?.badgeLine
                content.mode = next?.mode
                content.subtitle = "\(leg.walkMinutes) Min zu Fuß zu \(leg.destination.name)"
                content.countdownTo = leaveAt
                content.countdownLabel = "Losgehen"
                content.distanceText = nil
            } else if let next, !next.isWalk, let departure = next.departure {
                content.line = next.badgeLine
                content.mode = next.mode
                content.subtitle = "\(next.badgeLine) → \(next.direction ?? next.destination.name)" + (next.origin.platform.map { " · \(next.mode.platformWord) \($0)" } ?? "")
                content.countdownTo = departure
                content.countdownLabel = "Abfahrt"
            } else {
                content.subtitle = leg.destination.name
                content.countdownTo = state.legETA ?? arrival
                content.countdownLabel = "Ankunft"
            }
        case .waiting:
            content.phase = .waiting
            content.symbol = leg.mode.symbol
            content.line = leg.badgeLine
            content.mode = leg.mode
            content.title = "\(leg.badgeLine) → \(leg.direction ?? leg.destination.name)"
            var parts: [String] = []
            if let platform = leg.origin.platform { parts.append("\(leg.mode.platformWord) \(platform)") }
            if leg.origin.delayMinutes > 0 { parts.append("+\(leg.origin.delayMinutes) Min") }
            parts.append(leg.origin.name)
            content.subtitle = parts.joined(separator: " · ")
            content.countdownTo = leg.departure
            content.countdownLabel = "Abfahrt"
            if state.departurePassed {
                content.title = "\(leg.badgeLine): Abfahrt vorbei"
                content.subtitle = "Kein Einstieg erkannt – Alternativen in der App"
                content.countdownTo = nil
            }
        case .riding:
            content.phase = .riding
            content.symbol = leg.mode.symbol
            content.line = leg.badgeLine
            content.mode = leg.mode
            content.title = "Aussteigen: \(leg.destination.name)"
            var parts: [String] = []
            if let remaining = state.stopsRemaining {
                parts.append(remaining <= 1 ? "Nächster Halt" : "noch \(remaining) Halte")
            }
            if let next = state.nextStopIndex, leg.stops.indices.contains(next), next < leg.stops.count - 1 {
                parts.append("nächster: \(leg.stops[next].name)")
            }
            content.subtitle = parts.isEmpty ? leg.badgeLine : parts.joined(separator: " · ")
            content.countdownTo = state.legETA ?? leg.arrival
            content.countdownLabel = "Ausstieg"
            if let remaining = state.legRemaining, state.isGPS { content.distanceText = DistanceText.short(remaining) }
            if state.awayFromVehicle { content.alert = "Du bist nicht auf der Strecke von \(leg.badgeLine)" }
        case .arrived:
            break
        }
        if content.alert != nil, problems.contains(where: \.isSevere) { content.phase = .problem }
        return content
    }
}
