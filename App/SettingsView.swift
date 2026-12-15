import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $model.settings.detectPlatform) {
                        Label("Steig automatisch erkennen", systemImage: "location.fill.viewfinder")
                    }
                    Picker(selection: $model.settings.searchRadius) {
                        ForEach([500.0, 750, 1_000, 1_500, 2_000], id: \.self) { value in
                            Text(Formatting.distance(value)).tag(value)
                        }
                    } label: {
                        Label("Umkreis", systemImage: "scope")
                    }
                    Picker(selection: $model.settings.refreshSeconds) {
                        ForEach([15, 30, 60, 120], id: \.self) { value in
                            Text("\(value) s").tag(value)
                        }
                    } label: {
                        Label("Aktualisierung", systemImage: "arrow.clockwise")
                    }
                } header: {
                    Text("Abfahrten")
                } footer: {
                    Text("Der VRR liefert für viele Haltestellen die genaue Position jedes Steigs. Abfahrt vergleicht sie mit deinem Standort und zeigt die Busse an deinem Steig zuerst.")
                }

                Section("Wecker & Fahrt") {
                    Stepper(value: $model.settings.exitAlertMinutes, in: 1...10) {
                        Label("Ausstieg: \(model.settings.exitAlertMinutes) Min vorher", systemImage: "bell.badge")
                    }
                    Toggle(isOn: $model.settings.hapticsEnabled) {
                        Label("Haptisches Feedback", systemImage: "hand.tap")
                    }
                }

                Section("Berechtigungen") {
                    HStack {
                        Label("Standort", systemImage: "location")
                        Spacer()
                        Text(locationText).foregroundStyle(.secondary)
                    }
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Label("iOS-Einstellungen öffnen", systemImage: "gear")
                    }
                }

                Section {
                    Label("Widget hinzufügen: Home-Bildschirm gedrückt halten → „+“ → Abfahrt", systemImage: "square.grid.2x2")
                        .font(.subheadline)
                    Label("„Meine Linien“-Widget zeigt deine angepinnten Linien", systemImage: "pin")
                        .font(.subheadline)
                } header: {
                    Text("Widgets")
                }

                Section {
                    LabeledContent("Datenquelle", value: "VRR OpenService")
                    LabeledContent("Server", value: "keiner nötig")
                    LabeledContent("Version", value: appVersion)
                    ShareLink(item: DebugLogger.shared.logURL) {
                        Label("Diagnoseprotokoll teilen", systemImage: "doc.text.magnifyingglass")
                    }
                } header: {
                    Text("Über Abfahrt")
                } footer: {
                    Text("Abfahrt fragt alle Live-Daten direkt vom iPhone beim Verkehrsverbund Rhein-Ruhr ab. Kein Konto, kein Tracking, kein eigener Server. Angaben ohne Gewähr – keine offizielle VRR-App.")
                }

                Section {
                    Button("Alle Daten zurücksetzen", role: .destructive) { confirmReset = true }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AmbientBackground())
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "checkmark") }
                        .accessibilityLabel("Fertig")
                }
            }
            .confirmationDialog("Alles zurücksetzen?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Zurücksetzen", role: .destructive) {
                    Task { await model.resetAll() }
                }
            } message: {
                Text("Angepinnte Linien, Favoriten, Verlauf, Wecker und die aktuelle Fahrt werden gelöscht.")
            }
        }
    }

    private var locationText: String {
        switch model.location.status {
        case .authorizedWhenInUse, .authorizedAlways: "Erlaubt"
        case .denied: "Abgelehnt"
        case .restricted: "Eingeschränkt"
        default: "Nicht gefragt"
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return "\(version) (\(build))"
    }
}
