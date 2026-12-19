import SwiftUI
import CoreLocation

struct BoardFilterView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var temporary: Set<BoardMode>?
    @State private var permanent = false
    let departures: [Departure]

    private var hidden: Set<BoardMode> {
        permanent ? model.boardPreferences.hidden : (temporary ?? model.boardPreferences.hidden)
    }

    private func update(_ set: Set<BoardMode>) {
        if permanent {
            model.boardPreferences.hidden = set
            temporary = nil
        } else {
            temporary = set
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Gültigkeit", selection: $permanent) {
                        Text("Nur hier").tag(false)
                        Text("Dauerhaft").tag(true)
                    }.pickerStyle(.segmented)
                    HStack {
                        Button("Alle anzeigen") { update([]) }
                        Spacer()
                        if !permanent && temporary != nil {
                            Button("Standard nutzen") { temporary = nil }
                        }
                    }.buttonStyle(.borderless)
                } footer: {
                    Text(permanent
                        ? "Gilt für alle Abfahrtstafeln und ihre Check-in-Vorschläge. Änderungen übernehmen den neuen Standard auch hier. Die Routenplanung hat eigene Filter."
                        : "Gilt bis zum Verlassen dieser Tafel. Mit „Standard nutzen“ gelten wieder deine dauerhaften Einstellungen.")
                }
                Section("Verkehrsmittel anzeigen") {
                    ForEach(BoardMode.allCases) { mode in
                        Toggle(isOn: Binding(get: { !hidden.contains(mode) }, set: { visible in
                            var set = hidden
                            if visible { set.remove(mode) } else { set.insert(mode) }
                            update(set)
                        })) {
                            Label {
                                Text(mode.title)
                                Text("\(departures.filter { $0.boardMode == mode }.count) auf dieser Tafel")
                                    .font(.caption).foregroundStyle(.secondary)
                            } icon: {
                                Image(systemName: mode.mode.symbol).foregroundStyle(mode.mode.tint)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Verkehrsmittel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() } }
        }
    }
}

struct PersonalPlatformView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let stop: Stop
    @State private var kind = PersonalPlatform.Kind.rail
    @State private var name = ""
    @State private var message = ""
    private var key: String { AppModel.globalStopID(stop.id) }
    private var marks: [PersonalPlatform] { model.boardPreferences.marks.filter { $0.station == key } }
    private var label: String { PersonalPlatform.clean(name) }

    private func current(_ now: Date) -> GeoPoint? {
        guard model.location.isAuthorized, let fix = model.location.current,
              (0...12).contains(now.timeIntervalSince(fix.timestamp)), fix.speed < 2.5,
              fix.horizontalAccuracy > 0, fix.horizontalAccuracy <= 16,
              let point = model.location.point else { return nil }
        let anchors = [stop.coordinate].compactMap { $0 } + model.board(for: stop).departures.compactMap(\.platform?.coordinate)
        return anchors.contains { point.distance(to: $0) <= (kind == .rail ? 400 : 200) } ? point : nil
    }

    private func save() {
        guard !label.isEmpty, let point = current(Date()) else { return }
        let value = PersonalPlatform(id: UUID(), station: key, stationName: stop.fullName,
                                     label: label, kind: kind, point: point)
        model.boardPreferences.marks.removeAll {
            $0.station == key && ($0.point.distance(to: point) < 3 || ($0.label == label && $0.kind == kind && $0.point.distance(to: point) < 15))
        }
        model.boardPreferences.marks.append(value)
        model.settings.detectPlatform = true
        message = "\(kind.rawValue) \(label) gespeichert"
        name = ""
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(stop.fullName).font(.headline)
                    Picker("Art", selection: $kind) {
                        ForEach(PersonalPlatform.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    TextField("Nummer oder Bezeichnung, z. B. 4", text: $name)
                        .autocorrectionDisabled().textInputAutocapitalization(.characters)
                    TimelineView(.periodic(from: .now, by: 2)) { context in
                        VStack(alignment: .leading, spacing: 8) {
                            if current(context.date) == nil {
                                Text("Bleib an dieser Haltestelle stehen. Zum Speichern braucht die App einen aktuellen Standort mit höchstens 16 m Ungenauigkeit.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Button("Hier als \(kind.rawValue) \(label) speichern", systemImage: "mappin.and.ellipse", action: save)
                                .disabled(label.isEmpty || current(context.date) == nil)
                        }
                    }
                    if !message.isEmpty { Text(message).foregroundStyle(.green) }
                } footer: {
                    Text("Die Markierung bleibt lokal. In unmittelbarer Nähe hat sie Vorrang und aktiviert die Steigerkennung. Ein Punkt direkt am selben Ort wird ersetzt. Verwende die Nummer der Tafel, damit Abfahrten zugeordnet werden können.")
                }
                if !marks.isEmpty {
                    Section("Meine Punkte · zum Löschen wischen") {
                        ForEach(marks) { mark in
                            LabeledContent(mark.kind.rawValue + " " + mark.label) {
                                if let point = model.location.point { Text(Formatting.distance(point.distance(to: mark.point))) }
                            }
                        }.onDelete { offsets in
                            let ids = Set(offsets.map { marks[$0].id })
                            model.boardPreferences.marks.removeAll { ids.contains($0.id) }
                            message = ""
                        }
                    }
                }
            }
            .navigationTitle("Mein Standort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() } }
            .onAppear {
                if !stop.modes.contains(where: \.usesTrack) && !model.board(for: stop).departures.contains(where: { $0.mode.usesTrack }) { kind = .bus }
                model.location.start()
            }
        }
    }
}
