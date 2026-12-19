import SwiftUI
import CoreLocation

struct StationSignsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let stop: Stop
    let tracks: [String]
    @State private var track = ""
    @State private var letter = "A"
    @State private var saved = ""

    private var key: String { AppModel.globalStopID(stop.id) }
    private var layout: StationLayout? { StationLayout.all[key] }

    private func fix(at date: Date) -> GeoPoint? {
        guard model.location.isAuthorized, let location = model.location.current,
              (0...10).contains(date.timeIntervalSince(location.timestamp)),
              location.horizontalAccuracy > 0, location.horizontalAccuracy <= 10,
              location.speed < 2, let point = model.location.point else { return nil }
        let edges = layout?.edges.filter { $0.track == track } ?? []
        if !edges.isEmpty {
            return edges.contains { (RoutePath($0.points).project(point)?.offset ?? .infinity) <= 16 } ? point : nil
        }
        let candidates = model.board(for: stop).departures.filter {
            $0.mode.usesTrack && PlatformLocator.label($0.platform?.label ?? "", rail: true) == track
        }
        return candidates.compactMap(\.platform?.coordinate).contains { $0.distance(to: point) < 280 } ? point : nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(stop.fullName).font(.headline)
                    Text("\(layout?.edges.count ?? 0) kartierte Bahnsteigkanten · \(layout?.signs.count ?? 0) Abschnittsschilder")
                    if let accuracy = model.location.current?.horizontalAccuracy, accuracy > 0 {
                        Label("GPS-Genauigkeit etwa \(Formatting.distance(accuracy))", systemImage: "scope")
                    }
                } footer: {
                    Text("GPS kann parallel liegende Gleise und Bahnhofsebenen verwechseln. Prüfe die Beschilderung vor Ort.")
                }
                if !tracks.isEmpty {
                    Section {
                        Picker("Gleis", selection: $track) {
                            ForEach(tracks, id: \.self) { Text($0).tag($0) }
                        }
                        Picker("Abschnitt", selection: $letter) {
                            ForEach(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map { String($0) }, id: \.self) { Text($0).tag($0) }
                        }
                        TimelineView(.periodic(from: .now, by: 2)) { context in
                            VStack(alignment: .leading, spacing: 8) {
                                Button("Schild hier speichern", systemImage: "mappin.and.ellipse") {
                                    guard let point = fix(at: Date()), tracks.contains(track) else { return }
                                    var list = model.personalSigns[key] ?? []
                                    list.removeAll { $0.track == track && $0.section == letter }
                                    list.append(SectionSign(track: track, section: letter, point: point))
                                    model.personalSigns[key] = list
                                    saved = "Gleis \(track) · \(letter) gespeichert"
                                }.disabled(fix(at: context.date) == nil || track.isEmpty)
                                if fix(at: context.date) == nil {
                                    Text("Bleib am gewählten Gleis beim Schild stehen. Benötigt wird ein aktueller Standort mit höchstens 10 m Ungenauigkeit.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if !saved.isEmpty { Text(saved).foregroundStyle(.green) }
                    } header: {
                        Text("Eigenes Abschnittsschild")
                    } footer: {
                        Text("Nur direkt am Schild speichern. Die Koordinate bleibt lokal in der App. Erneutes Speichern ersetzt deinen Punkt für dieses Gleis und diesen Buchstaben.")
                    }
                }
                if let signs = model.personalSigns[key], !signs.isEmpty {
                    Section("Meine Schilder") {
                        ForEach(Array(signs.enumerated()), id: \.offset) { _, sign in
                            Text("Gleis \(sign.track) · Abschnitt \(sign.section)")
                        }.onDelete { offsets in
                            var remaining = signs
                            remaining.remove(atOffsets: offsets)
                            model.personalSigns[key] = remaining
                            saved = ""
                        }
                    }
                }
                Section("Kartierte Schilder") {
                    let signs = layout?.signs ?? []
                    if signs.isEmpty { Text("Keine Schildkoordinaten verfügbar.") }
                    ForEach(tracks, id: \.self) { name in
                        let letters = Set(signs.filter { $0.track == name }.map(\.section)).sorted()
                        if !letters.isEmpty {
                            LabeledContent("Gleis " + name, value: letters.joined(separator: " · "))
                        }
                    }
                    Link("© OpenStreetMap-Mitwirkende · ODbL", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                }
            }
            .navigationTitle("Gleisabschnitte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() } }
            .onAppear { track = tracks.first ?? "" }
        }
    }
}
