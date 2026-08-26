import ActivityKit
import AlarmKit
import CoreLocation
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(AbfahrtModel.self) private var model
    @State private var notificationStatus = "Prüfen …"
    @State private var showDebug = false
    @State private var showResetConfirmation = false
    @State private var customServerDraft = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AbfahrtBackground()
                ScrollView {
                    LazyVStack(spacing: 15) {
                        permissionsCard
                        liveSettingsCard
                        dataSourceCard
                        widgetCard
                        privacyCard
                        diagnosticsCard
                        aboutCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("Mehr")
            .navigationDestination(isPresented: $showDebug) { DebugConsoleView() }
            .task { await refreshPermissions() }
            .confirmationDialog(
                "Alle Abfahrt-Daten löschen?",
                isPresented: $showResetConfirmation,
                titleVisibility: .visible
            ) {
                Button("Favoriten, Alarme und Einstellungen löschen", role: .destructive) {
                    model.clearAllUserData()
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Diese Aktion löscht ausschließlich lokale App-Daten. Sie kann nicht rückgängig gemacht werden.")
            }
        }
    }

    private var permissionsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Systemzugriffe", subtitle: "Alles bleibt unter deiner Kontrolle")
                permissionRow(
                    title: "Standort",
                    value: locationText,
                    symbol: "location.fill",
                    color: locationColor
                )
                permissionRow(
                    title: "Mitteilungen",
                    value: notificationStatus,
                    symbol: "bell.badge.fill",
                    color: notificationStatus == "Erlaubt" ? .green : .orange
                )
                permissionRow(
                    title: "AlarmKit",
                    value: alarmText,
                    symbol: "alarm.waves.left.and.right.fill",
                    color: alarmColor
                )
                permissionRow(
                    title: "Live Activities",
                    value: ActivityAuthorizationInfo().areActivitiesEnabled ? "Erlaubt" : "Ausgeschaltet",
                    symbol: "dynamic.island",
                    color: ActivityAuthorizationInfo().areActivitiesEnabled ? .green : .orange
                )

                HStack {
                    Button("Berechtigungen anfragen") {
                        Task {
                            model.locationService.requestPermission()
                            _ = await NotificationService.requestAuthorization()
                            _ = await model.alarmService.requestAuthorization()
                            await refreshPermissions()
                        }
                    }
                    .buttonStyle(.glassProminent)
                    Spacer()
                    Button("iOS-Einstellungen") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(.glass)
                }
            }
        }
    }

    private var liveSettingsCard: some View {
        @Bindable var model = model
        return GlassCard {
            VStack(alignment: .leading, spacing: 15) {
                SectionHeader(title: "Live-Monitor", subtitle: "Aktualisierung und Umgebung")

                settingLabel("Aktualisierung", value: "\(model.settings.refreshInterval) Sek")
                Picker("Intervall", selection: $model.settings.refreshInterval) {
                    Text("15 Sek").tag(15)
                    Text("30 Sek").tag(30)
                    Text("60 Sek").tag(60)
                    Text("2 Min").tag(120)
                }
                .pickerStyle(.segmented)

                settingLabel("Standardradius", value: radiusText)
                Slider(value: $model.settings.nearbyRadius, in: 250...3_000, step: 250)
                    .tint(.cyan)

                Picker("Alarmvorlauf", selection: $model.settings.defaultReminderLeadMinutes) {
                    ForEach([2, 5, 10, 15, 30], id: \.self) { Text("\($0) Minuten").tag($0) }
                }

                Stepper("Maximal \(model.settings.maxDepartures) Abfahrten", value: $model.settings.maxDepartures, in: 10...80, step: 10)

                Toggle("Haptisches Feedback", isOn: $model.settings.hapticsEnabled)
                Toggle("Karte standardmäßig öffnen", isOn: $model.settings.showMapByDefault)
            }
            .onChange(of: model.settings) { _, _ in model.saveSettings() }
        }
    }

    private var dataSourceCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 13) {
                SectionHeader(title: "Datenquelle", subtitle: "Keine API-Keys oder Konten erforderlich")
                Label(
                    model.settings.apiBaseURL.contains("openservice-test") ? "VRR OpenService · kostenloser Testzugang" : "Eigener VRR-/EFA-Server",
                    systemImage: "server.rack"
                )
                .font(.headline)
                Text(model.settings.apiBaseURL)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                TextField("https://…/openservice", text: $customServerDraft)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Button("Übernehmen") {
                        let clean = customServerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let url = URL(string: clean), url.scheme == "https" else { return }
                        model.settings.apiBaseURL = clean.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        model.saveSettings()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(customServerDraft.trimmingCharacters(in: .whitespaces).isEmpty)

                    Button("Offizieller Testzugang") {
                        model.settings.apiBaseURL = EFAClient.officialTestBaseURL
                        customServerDraft = ""
                        model.saveSettings()
                    }
                    .buttonStyle(.glass)
                }

                Text("Für Forschung, Entwicklung und private Hobby-Nutzung stellt der VRR den OpenService ohne Registrierung bereit. Für einen öffentlich angebotenen Dauerbetrieb empfiehlt der VRR einen Produktivzugang.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("VRR OpenData-Portal", destination: URL(string: "https://www.opendata-oepnv.de/ht/de/api")!)
                    .font(.subheadline.bold())
            }
        }
    }

    private var widgetCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Widgets & Dynamic Island", subtitle: "In iOS direkt konfigurierbar")
                infoRow("Widget-Vorschlag", model.pinnedStop?.displayName ?? "Noch keine Haltestelle", symbol: "pin.fill")
                infoRow("Aktive Live Activities", "\(model.liveActivityService.activeDepartureIDs.count)", symbol: "dynamic.island")
                Label("Widget gedrückt halten › Widget bearbeiten", systemImage: "hand.tap.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.cyan)
                Text("Dort kannst du jede VRR-Haltestelle suchen und optional genau eine Linie filtern. Die Stecknadel in der App bleibt nur als Vorschlag für neue Widgets erhalten.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var privacyCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 11) {
                SectionHeader(title: "Datenschutz", subtitle: "Privacy by design")
                Label("Kein Benutzerkonto", systemImage: "person.crop.circle.badge.checkmark")
                Label("Keine Werbung und kein Tracking", systemImage: "eye.slash.fill")
                Label("Standort nur für die direkte Umkreissuche", systemImage: "location.circle.fill")
                Label("Favoriten und Alarme lokal gespeichert", systemImage: "iphone.gen3.lock")
                Text("An den VRR werden nur die eingegebene Haltestellensuche beziehungsweise die Koordinate der Umkreissuche und die üblichen technischen HTTP-Daten übertragen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
    }

    private var diagnosticsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Diagnose", subtitle: "Hilfreich bei API- oder Build-Problemen")
                Button { showDebug = true } label: {
                    Label("Debug-Konsole öffnen", systemImage: "terminal.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.glass)
                ShareLink(item: DebugLogger.shared.logURL) {
                    Label("Debug-Log teilen", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.glass)
                Button("Alle lokalen App-Daten löschen", role: .destructive) {
                    showResetConfirmation = true
                }
                .buttonStyle(.glass)
            }
        }
    }

    private var aboutCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Über Abfahrt", subtitle: "Version 2.0.0 · Build 2")
                Text("Entwickelt für Robin mit SwiftUI, MapKit, CoreLocation, WidgetKit, ActivityKit und AlarmKit.")
                    .font(.subheadline)
                Link("Quellcode auf GitHub", destination: URL(string: "https://github.com/Robin9094707/Abfahrt")!)
                Text("Fahrplan- und Echtzeitdaten: Verkehrsverbund Rhein-Ruhr. Angaben ohne Gewähr. Abfahrt ist keine offizielle VRR-App.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func permissionRow(title: String, value: String, symbol: String, color: Color) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            StatusPill(text: value, color: color)
        }
        .font(.subheadline)
    }

    private func infoRow(_ title: String, _ value: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(title, systemImage: symbol).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .font(.subheadline)
    }

    private func settingLabel(_ title: String, value: String) -> some View {
        HStack { Text(title).font(.subheadline.bold()); Spacer(); Text(value).foregroundStyle(.secondary) }
    }

    private var radiusText: String {
        model.settings.nearbyRadius >= 1_000
            ? String(format: "%.1f km", model.settings.nearbyRadius / 1_000)
            : "\(Int(model.settings.nearbyRadius)) m"
    }

    private var locationText: String {
        switch model.locationService.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: "Erlaubt"
        case .notDetermined: "Nicht gefragt"
        case .denied: "Abgelehnt"
        case .restricted: "Eingeschränkt"
        @unknown default: "Unbekannt"
        }
    }

    private var locationColor: Color {
        switch model.locationService.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: .green
        case .denied, .restricted: .red
        default: .orange
        }
    }

    private var alarmText: String {
        switch model.alarmService.authorizationState {
        case .authorized: "Erlaubt"
        case .denied: "Abgelehnt"
        case .notDetermined: "Nicht gefragt"
        @unknown default: "Unbekannt"
        }
    }

    private var alarmColor: Color {
        model.alarmService.authorizationState == .authorized ? .green : .orange
    }

    private func refreshPermissions() async {
        let status = await NotificationService.authorizationStatus()
        notificationStatus = switch status {
        case .authorized, .provisional, .ephemeral: "Erlaubt"
        case .denied: "Abgelehnt"
        case .notDetermined: "Nicht gefragt"
        @unknown default: "Unbekannt"
        }
        model.alarmService.refreshAuthorization()
    }
}

struct DebugConsoleView: View {
    @State private var logger = DebugLogger.shared

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if logger.lines.isEmpty {
                            Text("Noch keine Diagnoseeinträge.").foregroundStyle(.gray)
                        }
                        ForEach(Array(logger.lines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundStyle(line.localizedCaseInsensitiveContains("error") ? .red : .green)
                                .textSelection(.enabled)
                                .id(index)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .onAppear { if !logger.lines.isEmpty { proxy.scrollTo(logger.lines.count - 1) } }
            }
        }
        .navigationTitle("Debug-Konsole")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: logger.logURL) { Image(systemName: "square.and.arrow.up") }
                Button("Leeren", role: .destructive) { logger.clear() }
            }
        }
    }
}
