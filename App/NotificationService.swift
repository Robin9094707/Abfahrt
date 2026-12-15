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

    /// Plant (oder ersetzt) eine Mitteilung mit fester ID.
    static func schedule(id: String, title: String, body: String, at date: Date, critical: Bool = false) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = critical ? .timeSensitive : .active
        content.threadIdentifier = "abfahrt"

        let interval = max(1, date.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            await MainActor.run { DebugLogger.shared.log("Notification scheduling error: \(error)") }
        }
    }

    /// Sofortige, leise Info (z. B. „Wecker wegen Verspätung verschoben“).
    static func post(id: String, title: String, body: String) async {
        await schedule(id: id, title: title, body: body, at: .now)
    }

    static func cancel(ids: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}
