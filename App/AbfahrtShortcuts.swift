import AppIntents
import Foundation

struct OpenNearbyDeparturesIntent: AppIntent {
    static var title: LocalizedStringResource = "Abfahrten in der Nähe öffnen"
    static var description = IntentDescription("Öffnet Abfahrt mit den Live-Abfahrten in deiner Nähe.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "Abfahrt wird geöffnet.")
    }
}

struct OpenFavoriteDeparturesIntent: AppIntent {
    static var title: LocalizedStringResource = "Meine Abfahrten öffnen"
    static var description = IntentDescription("Öffnet deine angeheftete Favoriten-Haltestelle in Abfahrt.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = SharedStore.loadWidgetSnapshot()?.stop.displayName ?? "deine Favoriten"
        return .result(dialog: IntentDialog(stringLiteral: "Abfahrt öffnet \(name)."))
    }
}

struct AbfahrtShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenNearbyDeparturesIntent(),
            phrases: [
                "Zeige Abfahrten mit \(.applicationName)",
                "Was fährt in der Nähe mit \(.applicationName)"
            ],
            shortTitle: "Abfahrten in der Nähe",
            systemImageName: "location.fill"
        )
        AppShortcut(
            intent: OpenFavoriteDeparturesIntent(),
            phrases: [
                "Öffne meine Abfahrten in \(.applicationName)",
                "Zeige meinen Abfahrtsmonitor mit \(.applicationName)"
            ],
            shortTitle: "Meine Abfahrten",
            systemImageName: "star.fill"
        )
    }
}

