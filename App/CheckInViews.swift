import SwiftUI

// MARK: - Schnell-Einchecken auf „Hier“

/// „Welche Fahrt nimmst du?“ – die nächsten Abfahrten am eigenen Steig als Ein-Tipp-Check-in.
struct CheckInPrompt: View {
    @Environment(AppModel.self) private var model
    let stop: Stop
    let hidden: Set<BoardMode>

    var body: some View {
        let departures = candidates
        if !departures.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Welche Fahrt nimmst du?", systemImage: "figure.walk.arrival")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Alle") { model.pickerHidden = hidden; model.showCheckInPicker = true }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                }
                HStack(spacing: 8) {
                    ForEach(departures) { departure in
                        Button {
                            Task { await model.quickCheckIn(departure) }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    LineBadge(line: departure.line, mode: departure.mode, size: .small)
                                    Spacer(minLength: 0)
                                    RealtimeDot(departure: departure)
                                }
                                Text(departure.destination)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Countdown(date: departure.time, cancelled: departure.isCancelled, font: .subheadline)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Surface.raised, in: .rect(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .cardPadding()
            .glassCard()
        }
    }

    private var candidates: [Departure] {
        let departures = model.board(for: stop).departures.filter { !hidden.contains($0.boardMode) && !$0.isCancelled && $0.time > .now.addingTimeInterval(-60) }
        if let match = model.detectedPlatform(for: stop, departures: model.board(for: stop).departures), match.isConfident {
            let mine = departures.filter(match.matches)
            if !mine.isEmpty { return Array(mine.prefix(3)) }
        }
        return Array(departures.prefix(3))
    }
}

/// Grün: Live-Daten, grau: nur Fahrplan.
struct RealtimeDot: View {
    let departure: Departure

    var body: some View {
        Circle()
            .fill(departure.isRealtime ? departure.statusColor : Color.secondary.opacity(0.5))
            .frame(width: 7, height: 7)
            .accessibilityLabel(departure.isRealtime ? "Live-Daten" : "Nur Fahrplan")
    }
}

extension Departure {
    /// Klartext, ob der Bus wirklich kommt.
    var realtimeExplanation: String {
        if isCancelled { return "Fällt aus" }
        guard isRealtime else { return "Nur Fahrplan – keine Live-Daten vom Fahrzeug" }
        switch delayMinutes {
        case 0: return "Live: Fahrzeug ist pünktlich unterwegs"
        case let minutes where minutes > 0: return "Live: \(minutes) Min später als geplant"
        default: return "Live: \(-delayMinutes) Min früher als geplant"
        }
    }
}

extension AppModel {
    /// Lädt den Fahrtverlauf und checkt ein.
    func quickCheckIn(_ departure: Departure) async {
        showCheckInPicker = false
        let freshRoute = await route(for: departure)
        await startCheckIn(departure, route: freshRoute)
    }
}

// MARK: - Auswahl-Sheet

struct CheckInPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let stop: Stop

    var body: some View {
        let departures = model.board(for: stop).departures.filter { !model.pickerHidden.contains($0.boardMode) && $0.time > .now.addingTimeInterval(-90) }
        let match = model.detectedPlatform(for: stop, departures: model.board(for: stop).departures)
        let mine = match.flatMap { m in m.isConfident ? departures.filter(m.matches) : nil } ?? []
        let others = departures.filter { d in !mine.contains(where: { $0.id == d.id }) }

        NavigationStack {
            List {
                Section {
                    Text("Tippe auf deine Fahrt. Abfahrt erkennt per GPS, wann du einsteigst, und verfolgt die Fahrt bis zum Ausstieg – auch wenn das Fahrzeug schneller oder langsamer ist.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                if !mine.isEmpty, let match {
                    Section("An deinem \(mine.first?.mode.platformWord ?? "Steig") \(match.label)") {
                        ForEach(mine.prefix(8)) { row($0) }
                    }
                }
                Section(mine.isEmpty ? "Nächste Abfahrten" : "Andere Steige") {
                    ForEach(others.prefix(30)) { row($0) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("Einchecken")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Schließen")
                }
            }
            .task { if model.isBoardStale(stop) { await model.loadBoard(for: stop) } }
        }
    }

    private func row(_ departure: Departure) -> some View {
        Button {
            Task { await model.quickCheckIn(departure) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                DepartureRow(departure: departure, isPinned: model.isPinned(departure))
                HStack(spacing: 6) {
                    RealtimeDot(departure: departure)
                    Text(departure.realtimeExplanation)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 6)
            }
        }
        .buttonStyle(.plain)
        .disabled(departure.isCancelled)
        .listRowBackground(Surface.card)
    }
}

// MARK: - Meldungen an einer Haltestelle

struct StopMessagesBanner: View {
    @Environment(AppModel.self) private var model
    let stop: Stop
    @State private var showAll = false

    var body: some View {
        let messages = model.messages(for: stop)
        if let first = messages.first {
            Button {
                showAll = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: first.symbol)
                        .font(.headline)
                        .foregroundStyle(first.isHighPriority ? Palette.cancel : Palette.delay)
                        .frame(width: 34, height: 34)
                        .background((first.isHighPriority ? Palette.cancel : Palette.delay).opacity(0.15), in: .circle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(first.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(messages.count > 1 ? "\(messages.count) Hinweise für diese Haltestelle" : first.kindTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .cardPadding()
                .glassCard(tint: Palette.delay)
            }
            .buttonStyle(.pressable)
            .sheet(isPresented: $showAll) {
                MessagesView(title: stop.name, fixedMessages: messages)
                    .environment(model)
            }
        }
    }
}
