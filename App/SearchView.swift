import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [Stop] = []
    @State private var isSearching = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if query.trimmingCharacters(in: .whitespaces).count < 2 {
                            suggestions
                        } else {
                            resultList
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("Suche")
            .searchable(text: $query, prompt: "Haltestelle, z. B. Essen Hbf")
            .appDestinations()
            .task(id: query) { await search() }
        }
    }

    // MARK: Ergebnisse

    @ViewBuilder
    private var resultList: some View {
        if isSearching && results.isEmpty {
            VStack(spacing: 0) { ForEach(0..<5, id: \.self) { _ in SkeletonRow() } }
                .cardPadding()
                .glassCard()
        } else if let error, results.isEmpty {
            StateCard(symbol: "wifi.exclamationmark", title: "Suche fehlgeschlagen", message: error, tint: Palette.delay)
        } else if results.isEmpty {
            StateCard(symbol: "magnifyingglass", title: "Nichts gefunden", message: "Versuche es mit Ort und Haltestelle, z. B. „Duisburg König-Heinrich-Platz“.")
        } else {
            VStack(spacing: 0) {
                ForEach(results) { stop in
                    NavigationLink(value: stop) { StopRow(stop: stop) }
                        .buttonStyle(.plain)
                    if stop.id != results.last?.id { Divider().opacity(0.5) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .glassCard()
        }
    }

    // MARK: Vorschläge

    @ViewBuilder
    private var suggestions: some View {
        if !model.nearbyStops.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "In der Nähe", symbol: "location.fill")
                stopList(Array(model.nearbyStops.prefix(5)))
            }
        }
        if !model.recentStops.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionTitle(title: "Zuletzt", symbol: "clock.arrow.circlepath")
                    Button("Leeren") { withAnimation { model.clearRecents() } }
                        .font(.caption.weight(.semibold))
                }
                stopList(model.recentStops)
            }
        }
        if model.nearbyStops.isEmpty && model.recentStops.isEmpty {
            StateCard(
                symbol: "magnifyingglass.circle.fill",
                title: "Haltestelle finden",
                message: "Suche nach jeder Haltestelle im VRR – mit Live-Abfahrten, Steigen und Karte."
            )
        }
    }

    private func stopList(_ stops: [Stop]) -> some View {
        VStack(spacing: 0) {
            ForEach(stops) { stop in
                NavigationLink(value: stop) { StopRow(stop: stop) }
                    .buttonStyle(.plain)
                if stop.id != stops.last?.id { Divider().opacity(0.5) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .glassCard()
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else {
            results = []
            error = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            var found = try await model.client.searchStops(text)
            if let point = model.location.point {
                for index in found.indices {
                    if let coordinate = found[index].coordinate { found[index].distance = point.distance(to: coordinate) }
                }
            }
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) {
                results = found
                error = nil
            }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}

struct StopRow: View {
    @Environment(AppModel.self) private var model
    let stop: Stop

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: stop.primaryMode.symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(stop.primaryMode.tint.gradient, in: .rect(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.name).font(.body.weight(.semibold)).lineLimit(1)
                HStack(spacing: 6) {
                    if let locality = stop.subtitle { Text(locality) }
                    if let distance = stop.distanceText { Text("· \(distance)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isFavorite(stop) {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}
