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
                    NavigationLink { SymbolLegend() } label: {
                        Label("Symbollegende", systemImage: "list.bullet.rectangle")
                    }
                }

                Section {
                    Toggle(isOn: $model.settings.detectPlatform) {
                        Label("Gleise und Steige erkennen", systemImage: "location.fill.viewfinder")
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
                    Text("Abfahrt vergleicht mehrere Standortmessungen mit VRR-Haltepunkten und kartierten Bahnsteigkanten. Unter „Gleisabschnitte“ kannst du am Bahnhof eigene Schilder speichern.")
                }

                Section {
                    Toggle(isOn: $model.settings.gpsTracking) {
                        Label("Fahrt per GPS verfolgen", systemImage: "location.north.line.fill")
                    }
                    Stepper(value: $model.settings.exitAlertMinutes, in: 1...10) {
                        Label("Ausstieg: \(model.settings.exitAlertMinutes) Min vorher", systemImage: "bell.badge")
                    }
                } header: {
                    Text("Fahrt")
                } footer: {
                    Text("Nach dem Einchecken erkennt Abfahrt per GPS, ob du im Bus sitzt, welcher Halt als Nächstes kommt und ob der Bus schneller oder langsamer als geplant ist. Der Ausstiegs-Wecker wird laufend nachgeführt.")
                }

                Section {
                    Toggle(isOn: $model.settings.navigationExitAlert) {
                        Label("Ausstiegs-Hinweis", systemImage: "figure.walk.arrival")
                    }
                    Toggle(isOn: $model.settings.navigationExitAlarm) {
                        Label("Ausstieg als Wecker (AlarmKit)", systemImage: "alarm.waves.left.and.right")
                    }
                    .disabled(!model.settings.navigationExitAlert)
                    Toggle(isOn: $model.settings.disruptionAlarm) {
                        Label("Wecker bei Ausfall & Anschlussverlust", systemImage: "exclamationmark.triangle")
                    }
                    Toggle(isOn: $model.settings.voiceWalking) {
                        Label("Gesprochene Anweisungen beim Laufen", systemImage: "speaker.wave.2")
                    }
                    Toggle(isOn: $model.settings.voiceOnlyWithHeadphones) {
                        Label("Nur mit Kopfhörern", systemImage: "headphones")
                    }
                    .disabled(!model.settings.voiceWalking)
                    Toggle(isOn: $model.settings.headphoneAnnouncements) {
                        Label("Ansagen über AirPods", systemImage: "airpods")
                    }
                } header: {
                    Text("Navigation")
                } footer: {
                    Text("Während der Navigation prüft Abfahrt laufend Echtzeit, Gleiswechsel und Ausfälle aller kommenden Abschnitte. Fällt ein Anschluss weg, klingelt ein Wecker und die schnellste Alternative mit Bus, Bahn und Fußweg wird vorgeschlagen. Sind AirPods verbunden, werden Ausstieg, Umstieg und Störungen angesagt – Fußweg-Anweisungen nur, wenn eingeschaltet.")
                }

                Section {
                    Stepper(value: $model.settings.reminderLeadMinutes, in: 1...30) {
                        Label("Vor Abfahrt: \(model.settings.reminderLeadMinutes) Min", systemImage: "alarm")
                    }
                    Stepper(value: $model.settings.leaveBufferMinutes, in: 0...30) {
                        Label("Puffer zum Losgehen: \(model.settings.leaveBufferMinutes) Min", systemImage: "figure.walk.departure")
                    }
                    Stepper(value: $model.settings.preWarnMinutes, in: 0...60, step: 5) {
                        Label(model.settings.preWarnMinutes == 0 ? "Vorwarnung: aus" : "Vorwarnung: \(model.settings.preWarnMinutes) Min vorher", systemImage: "bell")
                    }
                    Picker(selection: $model.settings.arrivalRadius) {
                        ForEach([300.0, 500, 600, 800, 1_000, 1_500, 2_000], id: \.self) { value in
                            Text(Formatting.distance(value)).tag(value)
                        }
                    } label: {
                        Label("Haltestellen-Wecker", systemImage: "mappin.and.ellipse")
                    }
                    Toggle(isOn: $model.settings.hapticsEnabled) {
                        Label("Haptisches Feedback", systemImage: "hand.tap")
                    }
                } header: {
                    Text("Wecker – Standardwerte")
                } footer: {
                    Text("Alle Wecker nutzen AlarmKit und klingeln auch im Stumm-Modus. Verspätungen und Verfrühungen werden automatisch übernommen.")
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
                    Label("Live-Aktivität zeigt deine Fahrt auf dem Sperrbildschirm", systemImage: "iphone.gen3.radiowaves.left.and.right")
                        .font(.subheadline)
                } header: {
                    Text("Widgets")
                }

                Section {
                    LabeledContent("Datenquelle", value: "VRR OpenService")
                    LabeledContent("Schnittstellen", value: "Abfahrten, Fahrtverlauf, Umkreis, Suche, Linienverlauf, Verkehrsinfo")
                        .font(.footnote)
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
            .background(Color.black)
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
