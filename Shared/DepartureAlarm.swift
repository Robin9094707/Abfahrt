import AlarmKit
import ActivityKit
import AppIntents
import Foundation
import SwiftUI

struct DepartureAlarmMetadata: AlarmMetadata {
    var reminderID: String
    var line: String
    var destination: String
    var stopName: String
    var departureDate: Date
    var mode: TransitMode
}

enum DepartureAlarmFactory {
    static func attributes(
        reminderID: UUID,
        departure: Departure
    ) -> AlarmAttributes<DepartureAlarmMetadata> {
        let snoozeButton = AlarmButton(
            text: "5 Minuten",
            textColor: departure.mode.tintColor,
            systemImageName: "clock.arrow.circlepath"
        )
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: "\(departure.line) fährt gleich"),
            secondaryButton: snoozeButton,
            secondaryButtonBehavior: .countdown
        )
        let pauseButton = AlarmButton(
            text: "Pausieren",
            textColor: departure.mode.tintColor,
            systemImageName: "pause.fill"
        )
        let countdown = AlarmPresentation.Countdown(
            title: LocalizedStringResource(stringLiteral: "\(departure.line) · \(departure.destination)"),
            pauseButton: pauseButton
        )
        let resumeButton = AlarmButton(
            text: "Fortsetzen",
            textColor: departure.mode.tintColor,
            systemImageName: "play.fill"
        )
        let paused = AlarmPresentation.Paused(
            title: "Abfahrtserinnerung pausiert",
            resumeButton: resumeButton
        )
        let metadata = DepartureAlarmMetadata(
            reminderID: reminderID.uuidString,
            line: departure.line,
            destination: departure.destination,
            stopName: departure.stop.displayName,
            departureDate: departure.effectiveTime,
            mode: departure.mode
        )
        return AlarmAttributes(
            presentation: AlarmPresentation(alert: alert, countdown: countdown, paused: paused),
            metadata: metadata,
            tintColor: departure.mode.tintColor
        )
    }

    static func configuration(
        reminderID: UUID,
        departure: Departure,
        secondsUntilAlert: TimeInterval
    ) -> AlarmManager.AlarmConfiguration<DepartureAlarmMetadata> {
        let durations = Alarm.CountdownDuration(
            preAlert: max(1, secondsUntilAlert),
            postAlert: 5 * 60
        )
        let sound: AlertConfiguration.AlertSound = .default
        return AlarmManager.AlarmConfiguration(
            countdownDuration: durations,
            schedule: nil,
            attributes: attributes(reminderID: reminderID, departure: departure),
            stopIntent: StopDepartureAlarmIntent(alarmID: reminderID.uuidString),
            secondaryIntent: nil,
            sound: sound
        )
    }
}

struct PauseDepartureAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Abfahrtserinnerung pausieren"
    @Parameter(title: "Alarm-ID") var alarmID: String
    init(alarmID: String) { self.alarmID = alarmID }
    init() { alarmID = "" }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try AlarmManager.shared.pause(id: id) }
        return .result()
    }
}

struct ResumeDepartureAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Abfahrtserinnerung fortsetzen"
    @Parameter(title: "Alarm-ID") var alarmID: String
    init(alarmID: String) { self.alarmID = alarmID }
    init() { alarmID = "" }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try AlarmManager.shared.resume(id: id) }
        return .result()
    }
}

struct StopDepartureAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Abfahrtserinnerung beenden"
    @Parameter(title: "Alarm-ID") var alarmID: String
    init(alarmID: String) { self.alarmID = alarmID }
    init() { alarmID = "" }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
        return .result()
    }
}

extension TransitMode {
    var tintColor: Color {
        switch self {
        case .train: .indigo
        case .regionalTrain: .purple
        case .sBahn: .green
        case .uBahn: .blue
        case .tram: .red
        case .bus: .cyan
        case .ferry: .teal
        case .taxi: .orange
        case .unknown: .secondary
        }
    }
}
