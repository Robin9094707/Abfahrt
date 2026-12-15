import AlarmKit
import ActivityKit
import AppIntents
import Foundation
import SwiftUI

struct DepartureAlarmMetadata: AlarmMetadata {
    var line: String
    var title: String
    var subtitle: String
    var eventDate: Date
    var mode: TransitMode
}

enum DepartureAlarmFactory {
    static func configuration(
        id: UUID,
        metadata: DepartureAlarmMetadata,
        alertTitle: String,
        secondsUntilAlert: TimeInterval
    ) -> AlarmManager.AlarmConfiguration<DepartureAlarmMetadata> {
        let tint = metadata.mode.tint
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: alertTitle),
            secondaryButton: AlarmButton(text: "1 Min", textColor: tint, systemImageName: "clock.arrow.circlepath"),
            secondaryButtonBehavior: .countdown
        )
        let countdown = AlarmPresentation.Countdown(
            title: LocalizedStringResource(stringLiteral: metadata.title),
            pauseButton: AlarmButton(text: "Pause", textColor: tint, systemImageName: "pause.fill")
        )
        let paused = AlarmPresentation.Paused(
            title: "Erinnerung pausiert",
            resumeButton: AlarmButton(text: "Weiter", textColor: tint, systemImageName: "play.fill")
        )
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: alert, countdown: countdown, paused: paused),
            metadata: metadata,
            tintColor: tint
        )
        return AlarmManager.AlarmConfiguration(
            countdownDuration: Alarm.CountdownDuration(preAlert: max(1, secondsUntilAlert), postAlert: 60),
            schedule: nil,
            attributes: attributes,
            stopIntent: StopDepartureAlarmIntent(alarmID: id.uuidString),
            secondaryIntent: nil,
            sound: .default
        )
    }
}

struct PauseDepartureAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Erinnerung pausieren"
    @Parameter(title: "Alarm-ID") var alarmID: String
    init(alarmID: String) { self.alarmID = alarmID }
    init() { alarmID = "" }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try AlarmManager.shared.pause(id: id) }
        return .result()
    }
}

struct ResumeDepartureAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Erinnerung fortsetzen"
    @Parameter(title: "Alarm-ID") var alarmID: String
    init(alarmID: String) { self.alarmID = alarmID }
    init() { alarmID = "" }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try AlarmManager.shared.resume(id: id) }
        return .result()
    }
}

struct StopDepartureAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Erinnerung beenden"
    @Parameter(title: "Alarm-ID") var alarmID: String
    init(alarmID: String) { self.alarmID = alarmID }
    init() { alarmID = "" }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
        return .result()
    }
}
