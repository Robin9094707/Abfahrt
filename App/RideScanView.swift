import CoreLocation
import SwiftUI

struct RideScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var run: UUID?
    @State private var request: UUID?
    @State private var fixes: [RideFix] = []
    @State private var pool: RidePool?
    @State private var hits: [RideHit] = []
    @State private var elapsed = 0
    @State private var status = "Starte während der Fahrt. Für eine Zuordnung braucht die App Bewegung und ein gutes GPS-Signal."
    @State private var joining = false
    @State private var capturedAt = Date.distantPast

    var body: some View {
        @Bindable var model = model
        ZStack {
            AmbientBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 16) {
                        ZStack {
                            Circle().stroke(.secondary.opacity(0.18), lineWidth: 7)
                            Circle().trim(from: 0, to: CGFloat(elapsed) / 60)
                                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            VStack(spacing: 5) {
                                Image(systemName: "location.viewfinder").font(.title)
                                Text("\(60 - elapsed) s").monospacedDigit().font(.headline)
                            }
                        }.frame(width: 105, height: 105)
                        Text(status).multilineTextAlignment(.center).font(.subheadline)
                        Button {
                            if run == nil { begin() } else { finish("Scan beendet.") }
                        } label: {
                            Label(run != nil ? "Scan stoppen" : (elapsed == 0 ? "Fahrt erkennen" : "Erneut scannen"),
                                  systemImage: run != nil ? "stop.fill" : "location.viewfinder")
                                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(joining || model.checkIn != nil || model.navigation != nil)
                        if model.navigation != nil || model.checkIn != nil {
                            Text("Beende zuerst die laufende Fahrt oder Navigation.").font(.footnote)
                        }
                    }.cardPadding().glassCard()
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Automatisch einchecken", isOn: $model.boardPreferences.automatic)
                        if !model.settings.gpsTracking {
                            Text("Automatischer Check-in braucht die GPS-Fahrtverfolgung in den Einstellungen.").font(.footnote).foregroundStyle(Palette.delay)
                        }
                        Text("Nur im gestarteten Scan bei einem stabilen, eindeutigen Treffer mit Echtzeitdaten. Kein Ticketkauf. Parallele Linien können sich ähneln.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.cardPadding().glassCard()
                    if !hits.isEmpty {
                        SectionTitle(title: "Passende Fahrten", symbol: "point.3.connected.trianglepath.dotted")
                        ForEach(Array(hits.prefix(4))) { hit in
                            result(hit)
                        }
                    }
                    Text("Abfahrt vergleicht Richtung, Streckenverlauf und Zeiten. Deine Messreihe bleibt im Arbeitsspeicher. Der VRR erhält Anfragen für mögliche Haltestellen und Linien. Die Anzeigefilter gelten hier nicht.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding()
            }
        }
        .navigationTitle("Meine Fahrt erkennen")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: run) {
            if let run { await scan(run) }
        }
        .task(id: request) {
            guard let request, let first = fixes.first, let last = fixes.last else { return }
            let loaded = await RidePool.load(first: first, last: last)
            guard !Task.isCancelled, self.request == request, run != nil else { return }
            pool = loaded
        }
        .onChange(of: phase) { _, value in
            if value != .active && run != nil { finish("Scan pausiert. Bitte erneut starten.") }
        }
        .onDisappear {
            if run != nil { finish("Scan beendet.") }
        }
    }

    private func result(_ hit: RideHit) -> some View {
        let d = hit.trip.departure
        let route = hit.trip.route
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                LineBadge(line: d.line, mode: d.mode)
                Text(d.destination).font(.headline)
            }
            Text("\(route[hit.segment].name) → \(route[hit.segment + 1].name)")
                .font(.subheadline)
            HStack {
                Label(d.isRealtime ? "Echtzeit" : "Fahrplan", systemImage: "clock")
                Spacer()
                Text("Ø \(Formatting.distance(hit.offset)) zur Strecke")
            }.font(.caption).foregroundStyle(.secondary)
            HStack {
                NavigationLink("Details") { DepartureDetailView(departure: d) }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Einchecken") { join(hit) }
                    .buttonStyle(.borderedProminent)
                    .disabled(joining || model.checkIn != nil || model.navigation != nil)
            }
        }.cardPadding().glassCard(tint: d.mode.tint)
    }

    private func begin() {
        guard model.location.isAuthorized else {
            model.location.requestPermission()
            status = "Bitte erlaube den genauen Standort und starte erneut."
            return
        }
        model.location.start()
        elapsed = 0
        pool = nil
        hits = []
        fixes = []
        request = nil
        status = "Warte auf Bewegung und präzise GPS-Punkte …"
        run = UUID()
    }

    private func finish(_ message: String) {
        run = nil
        request = nil
        fixes = []
        pool = nil
        status = message
    }

    private func join(_ hit: RideHit) {
        guard !joining, model.checkIn == nil, model.navigation == nil, phase == .active else { return }
        guard Date().timeIntervalSince(capturedAt) < 90,
              (hit.trip.route.last?.arrival ?? .distantPast) > Date() else {
            hits = []
            finish("Der Treffer ist veraltet. Bitte erneut scannen.")
            return
        }
        joining = true
        finish("Fahrt übernommen.")
        dismiss()
        Task {
            guard model.checkIn == nil, model.navigation == nil else { return }
            await model.startCheckIn(hit.trip.departure, route: hit.trip.route, recognizedSegment: hit.segment)
        }
    }

    private func scan(_ id: UUID) async {
        let start = Date()
        var leader = ""
        var since = start
        while !Task.isCancelled && run == id {
            let now = Date()
            elapsed = min(60, max(0, Int(now.timeIntervalSince(start))))
            if let fix = model.location.current, fix.timestamp >= start,
               fix.timestamp > (fixes.last?.time ?? .distantPast),
               fix.horizontalAccuracy > 0, fix.horizontalAccuracy <= 45,
               (0...4).contains(now.timeIntervalSince(fix.timestamp)), let point = model.location.point {
                fixes.append(RideFix(point: point, time: fix.timestamp, accuracy: fix.horizontalAccuracy))
            }
            if request == nil && RideRecognition.movement(fixes) {
                status = "Vergleiche deine Richtung mit VRR-Fahrten …"
                request = UUID()
            }
            if let pool {
                if let error = pool.error { finish(error); return }
                hits = pool.trips.compactMap { RideRecognition.evaluate($0, fixes: fixes, now: now) }
                    .sorted { $0.score < $1.score }
                if !hits.isEmpty { capturedAt = now }
                if pool.complete, RideRecognition.decisive(hits), let first = hits.first {
                    if leader != first.id { leader = first.id; since = now }
                    status = "Eine Fahrt passt gut. Prüfe weitere Messungen …"
                    if now.timeIntervalSince(since) >= 6 {
                        if model.boardPreferences.automatic && model.settings.gpsTracking {
                            join(first)
                        } else {
                            finish("Eine Fahrt passt besonders gut. Prüfe Richtung und Linie.")
                        }
                        return
                    }
                } else {
                    leader = ""
                    status = hits.isEmpty ? "Vergleiche Position und Fahrplan …" : "Mögliche Treffer. Bitte prüfe die Fahrt."
                }
            }
            if elapsed >= 60 {
                if !hits.isEmpty { finish("Bitte wähle deine Fahrt. Kein eindeutiger automatischer Check-in.") }
                else if fixes.count < 4 { finish("Zu wenige genaue GPS-Punkte. Versuche es bei besserem Empfang.") }
                else if !RideRecognition.movement(fixes) { finish("Keine ausreichende Bewegung erkannt. Starte während der Fahrt.") }
                else { finish("Keine zuverlässige Zuordnung. Versuche es am nächsten Halt erneut.") }
                return
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }
}
