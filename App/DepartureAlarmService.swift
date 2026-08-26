import AlarmKit
import Foundation
import Observation

enum DepartureAlarmError: LocalizedError {
    case permissionDenied
    case departureTooSoon

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "AlarmKit ist nicht erlaubt. Aktiviere Abfahrt unter Einstellungen › Apps › Abfahrt › Alarme."
        case .departureTooSoon: "Diese Abfahrt ist für die gewählte Vorlaufzeit bereits zu nah."
        }
    }
}

@MainActor
@Observable
final class DepartureAlarmService {
    static let shared = DepartureAlarmService()

    private(set) var authorizationState = AlarmManager.shared.authorizationState

    func refreshAuthorization() {
        authorizationState = AlarmManager.shared.authorizationState
    }

    func requestAuthorization() async -> Bool {
        do {
            authorizationState = try await AlarmManager.shared.requestAuthorization()
            DebugLogger.shared.log("AlarmKit authorization: \(String(describing: authorizationState))")
            return authorizationState == .authorized
        } catch {
            DebugLogger.shared.log("AlarmKit authorization error: \(error)")
            return false
        }
    }

    func schedule(departure: Departure, leadMinutes: Int) async throws -> DepartureReminder {
        refreshAuthorization()
        if authorizationState == .notDetermined { _ = await requestAuthorization() }
        guard authorizationState == .authorized else { throw DepartureAlarmError.permissionDenied }

        let fireDate = departure.effectiveTime.addingTimeInterval(TimeInterval(-leadMinutes * 60))
        let seconds = fireDate.timeIntervalSinceNow
        guard seconds > 1 else { throw DepartureAlarmError.departureTooSoon }

        let id = UUID()
        let configuration = DepartureAlarmFactory.configuration(
            reminderID: id,
            departure: departure,
            secondsUntilAlert: seconds
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
        let reminder = DepartureReminder(
            id: id,
            departureID: departure.id,
            line: departure.line,
            destination: departure.destination,
            stopName: departure.stop.displayName,
            fireDate: fireDate,
            departureDate: departure.effectiveTime,
            createdAt: .now
        )
        await NotificationService.scheduleFallback(for: reminder)
        DebugLogger.shared.log("Alarm scheduled \(id) for \(departure.line) at \(fireDate)")
        return reminder
    }

    func cancel(id: UUID) {
        try? AlarmManager.shared.cancel(id: id)
        NotificationService.cancel(reminderID: id)
        DebugLogger.shared.log("Alarm cancelled \(id)")
    }
}

