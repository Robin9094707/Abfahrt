import Foundation
import UserNotifications

enum NotificationService {
    static func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            await MainActor.run { DebugLogger.shared.log("Notification authorization error: \(error)") }
            return false
        }
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func scheduleFallback(for reminder: DepartureReminder) async {
        guard reminder.fireDate > .now else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(reminder.line) fährt bald"
        content.subtitle = reminder.stopName
        content.body = "Richtung \(reminder.destination)"
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.userInfo = ["departureID": reminder.departureID]

        let interval = max(1, reminder.fireDate.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(
            identifier: "departure-\(reminder.id.uuidString)",
            content: content,
            trigger: trigger
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            await MainActor.run { DebugLogger.shared.log("Notification scheduling error: \(error)") }
        }
    }

    static func cancel(reminderID: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: ["departure-\(reminderID.uuidString)"]
        )
    }
}

