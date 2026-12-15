import AppIntents
import Foundation

struct OpenHereIntent: AppIntent {
    static var title: LocalizedStringResource = "Was fährt hier?"
    static var description = IntentDescription("Öffnet Abfahrt mit den Abfahrten an der Haltestelle, an der du stehst.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct OpenPinnedIntent: AppIntent {
    static var title: LocalizedStringResource = "Meine Linien öffnen"
    static var description = IntentDescription("Öffnet deine angepinnten Linien.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct AbfahrtShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenHereIntent(),
            phrases: [
                "Was fährt hier mit \(.applicationName)",
                "Zeige Abfahrten mit \(.applicationName)"
            ],
            shortTitle: "Was fährt hier?",
            systemImageName: "location.fill"
        )
        AppShortcut(
            intent: OpenPinnedIntent(),
            phrases: [
                "Öffne meine Linien in \(.applicationName)"
            ],
            shortTitle: "Meine Linien",
            systemImageName: "pin.fill"
        )
    }
}
