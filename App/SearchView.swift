import SwiftUI

/// Suche nach Linien, Zielen und Haltestellen – mit Fokus auf das, was in deiner Nähe fährt.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("networkSearch") private var network = false
    @State private var query = ""
    @State private var stops: [Stop] = []
    @State private var lines: [LineMatch] = []
    @State private var isSearching = false
    @State private var error: String?

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isLineQuery: Bool { AppModel.looksLikeLine(trimmed) }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        Picker("Suchbereich", selection: $network) {
                            Text("In der Nähe").tag(false)
                            Text("Ganzer VRR").tag(true)
                        }.pickerStyle(.segmented)
                        if network && trimmed.isEmpty {
                            StateCard(symbol: "train.side.front.car", title: "Linien und Züge im VRR",
                                      message: "Suche ohne Standort nach RE 1, S 1, U79, 934 oder einer Zugnummer. Du kannst auch direkt einen Bahnhof eingeben.")
                        } else if network && isLineQuery {
                            NetworkSearchView(query: trimmed).id(trimmed)
                        } else if trimmed.isEmpty {
                            suggestions
                        } else {
                            results
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("Suche")
            .searchable(text: $query, prompt: "Linie, Ziel oder Haltestelle")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SymbolLegend() } label: {
                        Label("Symbollegende", systemImage: "questionmark.circle")
                    }
                }
            }
            .appDestinations()
            .task(id: String(network) + query) { await search() }
        }
    }

    // MARK: Ergebnisse

    @ViewBuilder
    private var results: some View {
        let destinations = network || isLineQuery ? [] : model.destinationMatches(trimmed)

        if isLineQuery {
            lineResults
        }

        if !destinations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Richtung \(trimmed) in der Nähe", symbol: "arrow.triangle.turn.up.right.circle.fill")
                VStack(spacing: 0) {
                    ForEach(destinations) { departure in
                        NavigationLink(value: departure) {
                            DepartureRow(departure: departure, isPinned: model.isPinned(departure), showStop: true)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { DepartureMenu(departure: departure) }
                        if departure.id != destinations.last?.id { Divider().opacity(0.4) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .glassCard()
            }
        }

        if trimmed.count >= 2 {
            stopResults
        }
    }

    @ViewBuilder
    private var lineResults: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Linie \(Departure.canonical(trimmed)) in deiner Nähe", symbol: "point.topleft.down.to.point.bottomright.curvepath.fill")
            if isSearching && lines.isEmpty {
                VStack(spacing: 0) { ForEach(0..<3, id: \.self) { _ in SkeletonRow() } }
                    .cardPadding()
                    .glassCard()
            } else if lines.isEmpty {
                Text(model.nearbyStops.isEmpty
                     ? "Ohne Standort kann Abfahrt keine Linien in deiner Nähe finden. Suche stattdessen eine Haltestelle."
                     : "Linie \(trimmed) fährt gerade an keiner Haltestelle in deiner Nähe.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .cardPadding()
                    .glassCard()
            } else {
                ForEach(lines) { match in
                    LineMatchCard(match: match)
                }
            }
        }
    }

    @ViewBuilder
    private var stopResults: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Haltestellen", symbol: "mappin.and.ellipse")
            if isSearching && stops.isEmpty {
                VStack(spacing: 0) { ForEach(0..<4, id: \.self) { _ in SkeletonRow() } }
                    .cardPadding()
                    .glassCard()
            } else if let error, stops.isEmpty {
                StateCard(symbol: "wifi.exclamationmark", title: "Suche fehlgeschlagen", message: error, tint: Palette.delay)
            } else if stops.isEmpty {
                if !isLineQuery {
                    StateCard(symbol: "magnifyingglass", title: "Nichts gefunden", message: "Versuche es mit Ort und Haltestelle, z. B. „Duisburg König-Heinrich-Platz“.")
                }
            } else {
                stopList(stops)
            }
        }
    }

    // MARK: Vorschläge

    @ViewBuilder
    private var suggestions: some View {
        let nearbyLines = model.nearbyLines
        if !nearbyLines.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Linien in der Nähe", symbol: "bus.fill", detail: "\(nearbyLines.count)")
                FlowLayout(spacing: 8) {
                    ForEach(nearbyLines) { line in
                        Button {
                            query = line.line
                        } label: {
                            LineBadge(line: line.line, mode: line.mode)
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .cardPadding()
                .glassCard()
            }
        }
        if !model.nearbyStops.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "Haltestellen in der Nähe", symbol: "location.fill")
                stopList(Array(model.nearbyStops.prefix(6)))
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
                title: "Linie oder Haltestelle finden",
                message: "Tippe eine Linie wie „923“ oder „U79“, ein Ziel wie „Hauptbahnhof“ oder eine Haltestelle."
            )
        }
    }

    private func stopList(_ stops: [Stop]) -> some View {
        VStack(spacing: 0) {
            ForEach(stops) { stop in
                NavigationLink(value: stop) { StopRow(stop: stop) }
                    .buttonStyle(.plain)
                if stop.id != stops.last?.id { Divider().opacity(0.4) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .glassCard()
    }

    // MARK: Suche

    private func search() async {
        let text = trimmed
        isSearching = false
        stops = []
        lines = []
        error = nil
        guard !text.isEmpty, !(network && isLineQuery) else {
            return
        }
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { if !Task.isCancelled { isSearching = false } }

        let lineQuery = AppModel.looksLikeLine(text)
        let lineTask = Task { () -> [LineMatch] in
            guard lineQuery else { return [] }
            return await model.searchLines(text)
        }
        do {
            var found: [Stop] = []
            if text.count >= 2 { found = try await model.searchStops(text) }
            let foundLines = await lineTask.value
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) {
                stops = found
                lines = foundLines
                error = nil
            }
        } catch is CancellationError {
        } catch {
            let foundLines = await lineTask.value
            guard !Task.isCancelled else { return }
            lines = foundLines
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Linien-Treffer

struct LineMatchCard: View {
    @Environment(AppModel.self) private var model
    let match: LineMatch

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LineBadge(line: match.line, mode: match.mode)
                VStack(alignment: .leading, spacing: 1) {
                    Text("→ \(match.destination)")
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text("ab \(match.stop.name)")
                        if let distance = match.stop.distanceText { Text("· \(distance)") }
                        if let platform = match.next?.platformText { Text("· \(platform)") }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let next = match.next {
                    Button {
                        model.togglePin(next)
                    } label: {
                        Image(systemName: model.isPinned(next) ? "pin.fill" : "pin")
                            .foregroundStyle(model.isPinned(next) ? Palette.accent : .secondary)
                            .frame(width: 36, height: 36)
                            .background(Surface.raised, in: .circle)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(model.isPinned(next) ? "Lösen" : "Anpinnen")
                }
            }
            HStack(spacing: 8) {
                ForEach(match.departures) { departure in
                    NavigationLink(value: departure) {
                        VStack(alignment: .leading, spacing: 2) {
                            Countdown(date: departure.time, cancelled: departure.isCancelled, font: .headline)
                            Text(Formatting.clock(departure.time))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(departure.isRealtime ? departure.statusColor : .secondary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Surface.raised, in: .rect(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                    .contextMenu { DepartureMenu(departure: departure) }
                }
            }
            if !match.otherStops.isEmpty {
                Text("Auch an: " + match.otherStops.prefix(3).map(\.name).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .cardPadding()
        .glassCard(tint: match.mode.tint)
    }
}

// MARK: - Fließ-Layout für Chips

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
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
