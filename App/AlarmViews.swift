import SwiftUI

// MARK: - Editor

struct AlarmEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: AlarmDraft

    var body: some View {
        NavigationStack {
            AlarmEditor(draft: draft) { dismiss() }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Schließen")
                    }
                }
        }
        .presentationDetents([.large])
    }
}

/// Bearbeitet einen intelligenten Wecker. Ohne eigenen NavigationStack, damit er auch im Planer funktioniert.
struct AlarmEditor: View {
    @Environment(AppModel.self) private var model
    let draft: AlarmDraft
    var onDone: () -> Void

    @State private var alarm: SmartAlarm
    @State private var plan: LeavePlan?
    @State private var planning = false
    @State private var saving = false

    init(draft: AlarmDraft, onDone: @escaping () -> Void) {
        self.draft = draft
        self.onDone = onDone
        _alarm = State(initialValue: draft.alarm)
    }

    var body: some View {
        List {
            header
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            if alarm.departure != nil, alarm.kind == .departure || alarm.kind == .leave {
                Section {
                    Picker("Art", selection: $alarm.kind) {
                        Text("Vor Abfahrt").tag(SmartAlarm.Kind.departure)
                        Text("Losgehen").tag(SmartAlarm.Kind.leave)
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            switch alarm.kind {
            case .departure, .exit:
                Section {
                    Stepper(value: $alarm.leadMinutes, in: 1...45) {
                        LabeledContent(alarm.kind == .exit ? "Vor Ankunft" : "Vor Abfahrt", value: "\(alarm.leadMinutes) Min")
                    }
                    if let fire = previewFireDate {
                        LabeledContent("Klingelt um", value: Formatting.clock(fire))
                            .foregroundStyle(Palette.accent)
                    }
                } footer: {
                    Text(alarm.kind == .exit
                         ? "Während der Fahrt wird der Wecker anhand deiner GPS-Position und der Haltestellen nachgeführt – fährt der Bus schneller oder langsamer, klingelt er trotzdem rechtzeitig."
                         : "Verspätungen und Verfrühungen werden laufend übernommen. Ändert sich die Abfahrt, verschiebt sich der Wecker automatisch.")
                }
                .listRowBackground(Surface.card)

            case .leave:
                leaveSection

            case .arrival:
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Auslösen ab", value: Formatting.distance(alarm.radius))
                        Slider(value: $alarm.radius, in: 150...3_000, step: 50)
                            .tint(Palette.accent)
                    }
                    if let point = model.location.point, let target = alarm.targetCoordinate {
                        LabeledContent("Aktuell entfernt", value: Formatting.distance(point.distance(to: target)))
                    }
                } footer: {
                    Text("Der Wecker klingelt, sobald du näher als \(Formatting.distance(alarm.radius)) an \(alarm.targetName) bist – egal ob im Bus, in der Bahn oder zu Fuß. Dafür nutzt Abfahrt deinen Standort auch im Hintergrund.")
                }
                .listRowBackground(Surface.card)
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Spacer()
                        if saving { ProgressView().tint(.white) }
                        Text(draft.isNew ? "Wecker stellen" : "Änderungen sichern").font(.headline)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Palette.accent)
                .disabled(saving || !canSave)

                if !draft.isNew {
                    Button(role: .destructive) {
                        model.deleteAlarm(alarm)
                        onDone()
                    } label: {
                        Text("Wecker löschen").frame(maxWidth: .infinity)
                    }
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        }
        .scrollContentBackground(.hidden)
        .background(Color.black)
        .navigationTitle(alarm.kindTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: planKey) { await updatePlan() }
    }

    // MARK: Teile

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: alarm.symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(Palette.accent.gradient, in: .rect(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                if let departure = alarm.departure {
                    HStack(spacing: 8) {
                        LineBadge(line: departure.line, mode: departure.mode, size: .small)
                        Text(departure.destination).font(.headline).lineLimit(1)
                    }
                    Text("\(Formatting.clock(departure.time)) ab \(alarm.targetName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(departure.realtimeExplanation)
                        .font(.caption)
                        .foregroundStyle(departure.isRealtime ? departure.statusColor : .secondary)
                } else {
                    Text(alarm.targetName).font(.headline)
                    Text("Haltestellen-Wecker").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard(tint: Palette.accent)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var leaveSection: some View {
        Section {
            if let plan {
                LabeledContent("Fußweg", value: "\(plan.walkMinutes) Min" + (plan.distance.map { " · \(Formatting.distance($0))" } ?? ""))
                if plan.isEstimate {
                    Text(model.location.point == nil ? "Ohne Standort wird mit 10 Min Fußweg gerechnet." : "Geschätzt aus der Luftlinie.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                LabeledContent("Fußweg") {
                    if planning { ProgressView() } else { Text("–") }
                }
            }
            Stepper(value: $alarm.bufferMinutes, in: 0...30) {
                LabeledContent("Puffer", value: "\(alarm.bufferMinutes) Min")
            }
            Stepper(value: $alarm.preWarnMinutes, in: 0...60, step: 5) {
                LabeledContent("Vorwarnung", value: alarm.preWarnMinutes == 0 ? "Aus" : "\(alarm.preWarnMinutes) Min vorher")
            }
        } footer: {
            Text("Abfahrt berechnet deinen Fußweg zum Steig mit Apple Karten, addiert den Puffer und weckt dich, wenn du losgehen musst. Bewegst du dich oder hat der Bus Verspätung, wird neu gerechnet.")
        }
        .listRowBackground(Surface.card)

        if let plan, let departure = alarm.departure {
            let leaveAt = departure.time.addingTimeInterval(-plan.walkSeconds - TimeInterval(alarm.bufferMinutes * 60))
            Section {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Losgehen um").font(.caption).foregroundStyle(.secondary)
                        Text(Formatting.clock(leaveAt))
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(leaveAt < .now ? Palette.cancel : Palette.accent)
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        if alarm.preWarnMinutes > 0 {
                            Label(Formatting.clock(leaveAt.addingTimeInterval(-TimeInterval(alarm.preWarnMinutes * 60))), systemImage: "bell")
                        }
                        Label(Formatting.clock(departure.time), systemImage: departure.mode.symbol)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
                .animation(.snappy, value: leaveAt)
                if leaveAt < .now {
                    Text("Zeit ist knapp – du müsstest eigentlich schon unterwegs sein.")
                        .font(.caption)
                        .foregroundStyle(Palette.cancel)
                }
            }
            .listRowBackground(Surface.card)
        }
    }

    // MARK: Logik

    private var planKey: String { "\(alarm.kind)" }

    private var canSave: Bool {
        guard alarm.kind != .arrival else { return alarm.targetCoordinate != nil }
        return !(alarm.departure?.isCancelled ?? false)
    }

    private var previewFireDate: Date? {
        switch alarm.kind {
        case .departure:
            return alarm.departure.map { $0.time.addingTimeInterval(-TimeInterval(alarm.leadMinutes * 60)) }
        case .exit:
            return model.checkIn?.arrivalTime.map { $0.addingTimeInterval(-TimeInterval(alarm.leadMinutes * 60)) }
        default:
            return nil
        }
    }

    private func updatePlan() async {
        guard alarm.kind == .leave, let departure = alarm.departure else { return }
        planning = true
        plan = await model.leavePlan(for: departure, bufferMinutes: alarm.bufferMinutes, preWarnMinutes: alarm.preWarnMinutes)
        planning = false
    }

    private func save() async {
        saving = true
        var value = alarm
        if value.kind == .leave, let plan { value.walkSeconds = plan.walkSeconds }
        if value.kind == .departure || value.kind == .leave {
            model.settings.reminderLeadMinutes = value.kind == .departure ? value.leadMinutes : model.settings.reminderLeadMinutes
            if value.kind == .leave {
                model.settings.leaveBufferMinutes = value.bufferMinutes
                model.settings.preWarnMinutes = value.preWarnMinutes
            }
        }
        if value.kind == .arrival { model.settings.arrivalRadius = value.radius }
        await model.saveAlarm(value)
        saving = false
        onDone()
    }
}

// MARK: - Planer: „Ich will um 14 Uhr diesen Bus nehmen“

struct AlarmPlannerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var stop: Stop?
    @State private var date = AlarmPlannerView.defaultDate
    @State private var departures: [Departure] = []
    @State private var loading = false
    @State private var error: String?
    @State private var query = ""
    @State private var results: [Stop] = []
    @State private var lineFilter = ""
    @State private var path: [Departure] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                stopSection
                if stop != nil {
                    timeSection
                    departuresSection
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("Bus planen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Schließen")
                }
            }
            .navigationDestination(for: Departure.self) { departure in
                AlarmEditor(draft: model.draftAlarm(kind: .leave, departure: departure)) { dismiss() }
            }
            .task(id: loadKey) { await load() }
            .task(id: query) { await search() }
            .onAppear { if stop == nil { stop = model.hereStop ?? model.favoriteStops.first } }
        }
    }

    private static var defaultDate: Date {
        let inOneHour = Date().addingTimeInterval(3_600)
        let calendar = Calendar.current
        let minute = calendar.component(.minute, from: inOneHour)
        return calendar.date(byAdding: .minute, value: (15 - minute % 15) % 15, to: inOneHour) ?? inOneHour
    }

    private var loadKey: String { "\(stop?.id ?? "")|\(Int(date.timeIntervalSince1970 / 60))" }

    // MARK: Haltestelle

    private var stopSection: some View {
        Section("Haltestelle") {
            if let stop {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stop.name).font(.headline)
                        if let subtitle = stop.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button("Ändern") { self.stop = nil }
                        .font(.subheadline.weight(.semibold))
                }
            } else {
                TextField("Haltestelle suchen", text: $query)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                let suggestions = query.count >= 2 ? results : Array((model.favoriteStops + model.nearbyStops.prefix(5) + model.recentStops.prefix(4)).uniqued())
                ForEach(suggestions) { candidate in
                    Button {
                        stop = candidate
                        query = ""
                    } label: {
                        HStack {
                            Image(systemName: candidate.primaryMode.symbol)
                                .foregroundStyle(candidate.primaryMode.tint)
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(candidate.name).foregroundStyle(.primary)
                                if let subtitle = candidate.subtitle {
                                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let distance = candidate.distanceText {
                                Text(distance).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listRowBackground(Surface.card)
    }

    // MARK: Zeit

    private var timeSection: some View {
        Section {
            DatePicker("Abfahrt ab", selection: $date, in: Date().addingTimeInterval(-600)..., displayedComponents: [.date, .hourAndMinute])
            TextField("Nur Linie (optional, z. B. 923)", text: $lineFilter)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
        } footer: {
            Text("Wähle danach deinen Bus. Abfahrt rechnet aus, wann du losgehen musst, und weckt dich per Systemwecker.")
        }
        .listRowBackground(Surface.card)
    }

    // MARK: Abfahrten

    @ViewBuilder
    private var departuresSection: some View {
        let visible = lineFilter.isEmpty ? departures : departures.filter { $0.canonicalLine.hasPrefix(Departure.canonical(lineFilter)) }
        Section("Abfahrten") {
            if loading && departures.isEmpty {
                ForEach(0..<4, id: \.self) { _ in SkeletonRow() }
            } else if let error {
                Text(error).foregroundStyle(.secondary)
            } else if visible.isEmpty {
                Text("Keine Abfahrten gefunden.").foregroundStyle(.secondary)
            } else {
                ForEach(visible) { departure in
                    NavigationLink(value: departure) {
                        DepartureRow(departure: departure)
                    }
                    .disabled(departure.isCancelled)
                }
            }
        }
        .listRowBackground(Surface.card)
    }

    private func load() async {
        guard let stop else { return }
        loading = true
        error = nil
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            let at = date < Date().addingTimeInterval(120) ? nil : date
            departures = try await model.client.departures(for: stop, limit: 40, at: at)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = []; return }
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        results = (try? await model.searchStops(text)) ?? []
    }
}

// MARK: - Zeile in „Meine“

struct AlarmRow: View {
    let alarm: SmartAlarm

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: alarm.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(alarm.isActive() ? Palette.accent : .secondary)
                .frame(width: 34, height: 34)
                .background((alarm.isActive() ? Palette.accent : Color.secondary).opacity(0.15), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let departure = alarm.departure, alarm.kind != .exit {
                        LineBadge(line: departure.line, mode: departure.mode, size: .small)
                    }
                    Text(alarm.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if let fire = alarm.fireDate, alarm.isActive() {
                    Text(Formatting.clock(fire))
                        .font(.headline)
                        .monospacedDigit()
                    Text("klingelt").font(.caption2).foregroundStyle(.secondary)
                } else if alarm.kind == .arrival, alarm.isActive() {
                    Text(Formatting.distance(alarm.radius)).font(.subheadline.weight(.semibold))
                    Text("Radius").font(.caption2).foregroundStyle(.secondary)
                } else if alarm.firedAt != nil {
                    Text("Erledigt").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var detail: String {
        if alarm.note == "cancelled" { return "Fahrt fällt aus – Wecker pausiert" }
        switch alarm.kind {
        case .departure:
            guard let departure = alarm.departure else { return alarm.kindTitle }
            return "\(alarm.leadMinutes) Min vor \(Formatting.clock(departure.time)) · \(departure.statusText)"
        case .leave:
            guard let departure = alarm.departure else { return alarm.kindTitle }
            let walk = alarm.walkSeconds.map { "\(Int(($0 / 60).rounded(.up))) Min Fußweg" } ?? "Fußweg wird berechnet"
            return "Bus \(Formatting.clock(departure.time)) · \(walk) + \(alarm.bufferMinutes) Min Puffer"
        case .exit:
            return "Per GPS nachgeführt · \(alarm.leadMinutes) Min vorher"
        case .arrival:
            return "Klingelt in \(Formatting.distance(alarm.radius)) Nähe"
        }
    }
}

extension Array where Element == Stop {
    func uniqued() -> [Stop] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Präsentation

/// Zeigt den Wecker-Editor auf der obersten Ebene (Root oder ein offenes Sheet).
struct AlarmEditorHost: ViewModifier {
    @Environment(AppModel.self) private var model
    let isRoot: Bool

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { (!isRoot || model.nestedSheets == 0) ? model.alarmDraft : nil },
                set: { model.alarmDraft = $0 }
            )) { draft in
                AlarmEditorSheet(draft: draft)
                    .environment(model)
            }
            .onAppear { if !isRoot { model.nestedSheets += 1 } }
            .onDisappear { if !isRoot { model.nestedSheets = max(0, model.nestedSheets - 1) } }
    }
}

extension View {
    func alarmEditorHost(isRoot: Bool = false) -> some View {
        modifier(AlarmEditorHost(isRoot: isRoot))
    }
}
