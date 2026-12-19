import SwiftUI

struct NetworkSearchView: View {
    @Environment(AppModel.self) private var model
    let query: String
    @State private var choices: [Stop] = []
    @State private var selected: Stop?
    @State private var departures: [Departure] = []
    @State private var loading = true
    @State private var error: String?
    @State private var date = Date()
    @State private var later = false
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "VRR · " + NetworkIndex.key(query), symbol: "point.3.connected.trianglepath.dotted")
            if let stop = selected {
                VStack(alignment: .leading, spacing: 12) {
                    Menu {
                        ForEach(choices) { choice in
                            Button(choice.name) { selected = choice }
                        }
                    } label: {
                        HStack {
                            Label(stop.name, systemImage: "mappin.circle.fill")
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                        }.font(.headline)
                    }
                    Toggle("Später abfahren", isOn: $later)
                    if later {
                        DatePicker("Abfahrt ab", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    }
                    if loading {
                        ProgressView("Abfahrten laden …")
                    } else if let error {
                        Text(error).foregroundStyle(Palette.delay)
                    } else if departures.isEmpty {
                        Text("Auf dieser Abfahrtstafel ist gerade kein Treffer. Wähle einen anderen Halt oder eine spätere Uhrzeit.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(departures) { departure in
                            NavigationLink(value: departure) {
                                DepartureRow(departure: departure, isPinned: model.isPinned(departure), showStop: false)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { DepartureMenu(departure: departure) }
                            if departure.id != departures.last?.id { Divider() }
                        }
                    }
                    Button("Neu laden", systemImage: "arrow.clockwise") { revision += 1 }
                        .disabled(loading)
                }.cardPadding().glassCard()
                Text("Oben den Halt wechseln. Die VRR-Tafel zeigt einen begrenzten Zeitraum. Für ICE, IC und EC stehen ausgewählte Bahnhöfe zur Wahl.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if loading {
                ProgressView()
            } else {
                Text(error ?? "Keine Zuordnung im Linienverzeichnis. Suche alternativ nach dem Bahnhof.")
            }
            Text("Linienindex aus Fahrplandaten der VRR AöR · Dezember 2026 · CC BY")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .task {
            guard selected == nil else { return }
            let index = await Task.detached { NetworkIndex.shared }.value
            guard !Task.isCancelled else { return }
            choices = index?.stops(for: query) ?? []
            selected = choices.first
            if index == nil { error = "Linienverzeichnis nicht verfügbar." }
            loading = selected != nil
        }
        .task(id: Request(stop: selected?.id, time: later ? date : nil, revision: revision)) {
            guard let stop = selected else { return }
            departures = []
            error = nil
            loading = true
            do {
                try await Task.sleep(for: .milliseconds(350))
                repeat {
                    let board = try await model.client.departures(for: stop, limit: 100, at: later ? date : nil)
                    try Task.checkCancellation()
                    departures = board.filter { NetworkIndex.matches($0, query: query) }
                    loading = false
                    if later { break }
                    try await Task.sleep(for: .seconds(max(30, model.settings.refreshSeconds)))
                } while !Task.isCancelled
            } catch {
                guard !Task.isCancelled else { return }
                departures = []
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    private struct Request: Equatable {
        let stop: String?
        let time: Date?
        let revision: Int
    }
}
