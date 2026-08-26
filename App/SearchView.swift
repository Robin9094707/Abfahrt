import SwiftUI

private enum SearchScope: String, CaseIterable, Identifiable {
    case stops = "Haltestellen"
    case lines = "Linien & Züge"
    var id: String { rawValue }
}

struct SearchView: View {
    @Environment(AbfahrtModel.self) private var model
    @State private var query = ""
    @State private var scope: SearchScope = .stops
    @State private var stops: [TransitStop] = []
    @State private var lines: [TransitLine] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AbfahrtBackground()
                ScrollView {
                    LazyVStack(spacing: 13) {
                        Picker("Suchbereich", selection: $scope) {
                            ForEach(SearchScope.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.bottom, 3)

                        if query.trimmingCharacters(in: .whitespaces).count < 2 {
                            suggestions
                        } else if isLoading {
                            GlassCard {
                                HStack(spacing: 12) {
                                    ProgressView().tint(.cyan)
                                    Text(scope == .stops ? "Haltestellen suchen …" : "Linien und Züge suchen …")
                                }
                            }
                        } else if let errorMessage {
                            EmptyGlassState(title: "Suche nicht möglich", message: errorMessage, symbol: "wifi.exclamationmark")
                        } else {
                            results
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Suchen")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: scope == .stops ? "Haltestelle oder Ort" : "z. B. U79, S1 oder RE 1")
            .navigationDestination(for: TransitStop.self) { StopDetailView(stop: $0) }
            .navigationDestination(for: TransitLine.self) { LineDetailView(line: $0) }
            .task(id: "\(scope.rawValue)|\(query)") { await performSearch() }
        }
    }

    @ViewBuilder
    private var suggestions: some View {
        if !model.favorites.isEmpty {
            SectionHeader(title: "Favoriten", subtitle: "Schnellzugriff")
            ForEach(model.favorites.prefix(5)) { stop in
                NavigationLink(value: stop) {
                    compactStop(stop, symbol: "star.fill", color: .yellow)
                }
                .buttonStyle(.plain)
            }
        }
        if !model.recentStops.isEmpty {
            SectionHeader(title: "Zuletzt geöffnet", subtitle: "Nur auf diesem Gerät")
            ForEach(model.recentStops.prefix(8)) { stop in
                NavigationLink(value: stop) {
                    compactStop(stop, symbol: "clock.arrow.circlepath", color: .cyan)
                }
                .buttonStyle(.plain)
            }
        }
        if model.favorites.isEmpty && model.recentStops.isEmpty {
            EmptyGlassState(
                title: "Finde deine Abfahrt",
                message: "Suche nach einer Haltestelle, einem Ort, einer Linie oder einem Zug.",
                symbol: "magnifyingglass"
            )
        }
    }

    @ViewBuilder
    private var results: some View {
        if scope == .stops {
            if stops.isEmpty {
                EmptyGlassState(title: "Keine Haltestelle", message: "Prüfe die Schreibweise oder ergänze den Ort.", symbol: "mappin.slash")
            } else {
                SectionHeader(title: "Haltestellen", subtitle: "\(stops.count) Treffer")
                ForEach(stops) { stop in
                    NavigationLink(value: stop) {
                        compactStop(stop, symbol: "tram.fill", color: .cyan)
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            if lines.isEmpty {
                EmptyGlassState(title: "Keine Linie", message: "Versuche die Liniennummer ohne Zusätze, zum Beispiel U79 oder S1.", symbol: "point.bottomleft.forward.to.point.topright.scurvepath")
            } else {
                SectionHeader(title: "Linien & Züge", subtitle: "\(lines.count) Treffer")
                ForEach(lines) { line in
                    NavigationLink(value: line) {
                        GlassCard {
                            HStack(spacing: 12) {
                                LineBadge(line: line.number, mode: line.mode)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.name).font(.headline).lineLimit(2)
                                    if let destination = line.destination {
                                        Text("Richtung \(destination)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func compactStop(_ stop: TransitStop, symbol: String, color: Color) -> some View {
        GlassCard {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .frame(width: 38, height: 38)
                    .background(color.opacity(0.13), in: .rect(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text(stop.name).font(.headline).lineLimit(2)
                    HStack {
                        if let locality = stop.locality, !stop.name.contains(locality) { Text(locality) }
                        if let distance = stop.shortDistance { Text("· \(distance)") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.isFavorite(stop) { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
        }
    }

    private func performSearch() async {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else {
            stops = []
            lines = []
            errorMessage = nil
            return
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            if scope == .stops {
                stops = try await model.searchStops(clean)
            } else {
                lines = try await model.searchLines(clean)
            }
        } catch {
            errorMessage = error.localizedDescription
            DebugLogger.shared.log("Search error: \(error)")
        }
    }
}

struct LineDetailView: View {
    @Environment(AbfahrtModel.self) private var model
    let line: TransitLine
    @State private var stops: [TransitStop] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            AbfahrtBackground()
            ScrollView {
                LazyVStack(spacing: 12) {
                    GlassCard {
                        HStack(spacing: 14) {
                            LineBadge(line: line.number, mode: line.mode)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.name).font(.title2.bold())
                                if let destination = line.destination { Text("Richtung \(destination)").foregroundStyle(.secondary) }
                                Text(line.operatorName ?? line.mode.title).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if isLoading {
                        GlassCard { HStack { ProgressView(); Text("Linienverlauf laden …") } }
                    } else if let errorMessage {
                        EmptyGlassState(title: "Linienverlauf nicht verfügbar", message: errorMessage, symbol: "point.bottomleft.forward.to.point.topright.scurvepath")
                    } else {
                        SectionHeader(title: "Haltestellen", subtitle: "\(stops.count) Halte")
                        ForEach(stops) { stop in
                            NavigationLink(value: stop) {
                                GlassCard {
                                    HStack {
                                        Image(systemName: "circle.inset.filled").foregroundStyle(line.mode.tintColor)
                                        Text(stop.displayName).font(.subheadline.bold())
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle(line.number)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: TransitStop.self) { StopDetailView(stop: $0) }
        .task {
            do { stops = try await model.stops(for: line) }
            catch { errorMessage = error.localizedDescription }
            isLoading = false
        }
    }
}

