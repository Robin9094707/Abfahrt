import SwiftUI

/// Live-Abfahrtstafel einer Haltestelle: Steig-Erkennung, Steig-Filter,
/// angepinnte Linien und alle nächsten Abfahrten.
struct BoardSection: View {
    @Environment(AppModel.self) private var model
    let stop: Stop

    var here = false
    @State private var temporary: Set<BoardMode>?
    @State private var filters = false
    @State private var marking = false
    @State private var platformFilter: String?
    @State private var signs = false
    @State private var showAll = false

    private var board: StopBoard { model.board(for: stop) }

    private var tracks: [String] {
        let id = AppModel.globalStopID(stop.id)
        let layout = StationLayout.all[id]
        var names = Set(layout?.edges.map(\.track) ?? [])
        names.formUnion(layout?.signs.map(\.track) ?? [])
        names.formUnion(model.personalSigns[id]?.map(\.track) ?? [])
        for d in board.departures where d.mode.usesTrack {
            if let label = d.platform?.label { names.insert(PlatformLocator.label(label, rail: true)) }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        let hidden = temporary ?? model.boardPreferences.hidden
        let departures = board.departures.filter { !hidden.contains($0.boardMode) }
        let match = model.detectedPlatform(for: stop, departures: board.departures)
        let pinned = model.pinnedLines(at: stop).filter { pin in
            departures.contains { pin.matches($0) }
        }

        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Button {
                    filters = true
                } label: {
                    Label(hidden.isEmpty ? "Filter" : "Filter · \(hidden.count) aus",
                          systemImage: hidden.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                Spacer()
                Button("Standort benennen", systemImage: "mappin.and.ellipse") { marking = true }
            }.font(.subheadline.weight(.semibold))
            if here && model.checkIn == nil { CheckInPrompt(stop: stop, hidden: hidden) }
            if let match {
                PlatformBanner(match: match)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if model.settings.detectPlatform && !tracks.isEmpty {
                Button("Gleisabschnitte und eigene Schilder", systemImage: "signpost.right.and.left") {
                    signs = true
                }.font(.subheadline.weight(.semibold))
            }
            if !pinned.isEmpty, !departures.isEmpty {
                pinnedSection(pinned, departures: departures)
            }

            if platforms(departures).count > 1 {
                platformChips(departures, match: match)
            }

            if departures.isEmpty && !board.departures.isEmpty {
                StateCard(symbol: "line.3.horizontal.decrease.circle", title: "Alle Abfahrten ausgeblendet",
                          message: "Die Filter verbergen alle aktuellen Fahrten.",
                          actionTitle: "Nur hier alle anzeigen", action: { temporary = [] })
            } else {
                boardContent(departures, match: match)
            }
        }
        .animation(.smooth(duration: 0.35), value: match)
        .animation(.smooth(duration: 0.35), value: platformFilter)
        .sensoryFeedback(.selection, trigger: platformFilter)
        .onChange(of: platforms(departures)) { _, labels in
            if let value = platformFilter, !labels.contains(value) { platformFilter = nil }
        }
        .onChange(of: model.selectedTab) { _, _ in temporary = nil }
        .sheet(isPresented: $filters) {
            BoardFilterView(temporary: $temporary, departures: board.departures)
        }
        .sheet(isPresented: $marking) { PersonalPlatformView(stop: stop) }
        .sheet(isPresented: $signs) { StationSignsView(stop: stop, tracks: tracks) }
    }

    // MARK: Angepinnte Linien

    private func pinnedSection(_ pinned: [FavoriteLine], departures: [Departure]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Deine Linien hier", symbol: "pin.fill")
            VStack(spacing: 0) {
                ForEach(pinned) { favorite in
                    let next = departures.filter { favorite.matches($0) }.prefix(3)
                    PinnedLineRow(favorite: favorite, departures: Array(next))
                    if favorite.id != pinned.last?.id { Divider().opacity(0.5) }
                }
            }
            .cardPadding()
            .glassCard(tint: Palette.accent)
        }
    }

    // MARK: Steig-Filter

    private func platforms(_ departures: [Departure]) -> [String] {
        var seen = Set<String>()
        return departures.compactMap(\.platform?.label)
            .filter { seen.insert($0).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func platformChips(_ departures: [Departure], match: PlatformMatch?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(title: "Alle", symbol: "square.grid.2x2", value: nil, isHere: false)
                ForEach(platforms(departures), id: \.self) { label in
                    let word = departures.first(where: { $0.platform?.label == label })?.mode.platformWord ?? "Steig"
                    chip(title: "\(word) \(label)", symbol: nil, value: label, isHere: match?.isConfident == true && match?.label == label)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(title: String, symbol: String?, value: String?, isHere: Bool) -> some View {
        let selected = platformFilter == value
        return Button {
            platformFilter = value
        } label: {
            HStack(spacing: 5) {
                if isHere {
                    Image(systemName: "location.fill").font(.caption2)
                } else if let symbol {
                    Image(systemName: symbol).font(.caption2)
                }
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .chipBackground(selected: selected)
        .buttonStyle(.pressable)
    }

    // MARK: Abfahrten

    @ViewBuilder
    private func boardContent(_ departures: [Departure], match: PlatformMatch?) -> some View {
        if departures.isEmpty {
            if board.isLoading || board.updatedAt == nil && board.error == nil {
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { _ in SkeletonRow() }
                }
                .cardPadding()
                .glassCard()
            } else if let error = board.error {
                StateCard(
                    symbol: "wifi.exclamationmark",
                    title: "Keine Verbindung zum VRR",
                    message: error,
                    tint: Palette.delay,
                    actionTitle: "Erneut versuchen",
                    action: { Task { await model.loadBoard(for: stop) } }
                )
            } else {
                StateCard(
                    symbol: "moon.zzz.fill",
                    title: "Gerade keine Abfahrten",
                    message: "Für \(stop.name) sind in nächster Zeit keine Fahrten gemeldet."
                )
            }
        } else {
            let filtered = platformFilter.map { label in departures.filter { $0.platform?.label == label } } ?? departures
            if platformFilter == nil, let match, match.isConfident {
                let atMine = filtered.filter(match.matches)
                let others = filtered.filter { !match.matches($0) }
                if !atMine.isEmpty {
                    list(title: "An deinem \(atMine.first?.mode.platformWord ?? "Steig") \(match.label)", symbol: "location.fill", departures: atMine, highlight: match, limit: 8, tint: Palette.accent)
                }
                if !others.isEmpty {
                    list(title: atMine.isEmpty ? "Nächste Abfahrten" : "Andere Steige", symbol: "signpost.right.and.left", departures: others, highlight: nil, limit: showAll ? 60 : 8, tint: nil)
                }
            } else {
                list(title: "Nächste Abfahrten", symbol: "clock.fill", departures: filtered, highlight: match?.isConfident == true ? match : nil, limit: showAll ? 60 : 14, tint: nil)
            }
        }
    }

    private func list(title: String, symbol: String, departures: [Departure], highlight: PlatformMatch?, limit: Int, tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(title: title, symbol: symbol)
                LiveBadge(date: board.updatedAt)
                    .padding(.trailing, 4)
            }
            VStack(spacing: 0) {
                ForEach(departures.prefix(limit)) { departure in
                    NavigationLink(value: departure) {
                        DepartureRow(
                            departure: departure,
                            highlightPlatform: highlight?.matches(departure) == true,
                            isPinned: model.isPinned(departure)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu { DepartureMenu(departure: departure) }
                    if departure.id != departures.prefix(limit).last?.id {
                        Divider().opacity(0.5)
                    }
                }
                if departures.count > limit {
                    Button {
                        withAnimation(.smooth) { showAll = true }
                    } label: {
                        Label("\(departures.count - limit) weitere Abfahrten", systemImage: "chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .glassCard(tint: tint)
        }
    }
}

// MARK: - Steig-Banner

struct PlatformBanner: View {
    let match: PlatformMatch

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Palette.accent.gradient).frame(width: 46, height: 46)
                if match.alternative != nil {
                    Image(systemName: "arrow.left.and.right").foregroundStyle(.white)
                } else {
                    Text(match.label).font(.title3.weight(.heavy)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.55).frame(width: 40)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(match.title).font(.headline)
                if let section = match.section {
                    Label("Nahe Abschnitt " + section, systemImage: "signpost.right.fill")
                        .font(.subheadline.bold()).foregroundStyle(Palette.accent)
                }
                Text("GPS ±\(Formatting.distance(match.accuracy)) · Beschilderung prüfen")
                    .font(.caption).foregroundStyle(.secondary)
                if match.rail && match.personal == nil {
                    Text("© OpenStreetMap-Mitwirkende · VRR").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: "location.fill.viewfinder")
                .font(.title3)
                .foregroundStyle(Palette.accent)
                .symbolEffect(.pulse)
        }
        .cardPadding()
        .glassCard(tint: Palette.accent)
    }
}

// MARK: - Angepinnte Linie

struct PinnedLineRow: View {
    let favorite: FavoriteLine
    let departures: [Departure]

    var body: some View {
        HStack(spacing: 12) {
            LineBadge(line: favorite.line, mode: favorite.mode)
            VStack(alignment: .leading, spacing: 2) {
                Text("→ \(favorite.destination)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let first = departures.first, let platform = first.platformText {
                    Text(platform).font(.caption).foregroundStyle(.secondary)
                } else if departures.isEmpty {
                    Text("Keine Abfahrt in Kürze").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 10) {
                ForEach(Array(departures.enumerated()), id: \.element.id) { index, departure in
                    NavigationLink(value: departure) {
                        Countdown(
                            date: departure.time,
                            cancelled: departure.isCancelled,
                            font: index == 0 ? .title3 : .subheadline
                        )
                        .foregroundStyle(index == 0 ? Color.primary : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Kontextmenü

struct DepartureMenu: View {
    @Environment(AppModel.self) private var model
    let departure: Departure

    var body: some View {
        Button {
            model.togglePin(departure)
        } label: {
            if model.isPinned(departure) {
                Label("Linie lösen", systemImage: "pin.slash")
            } else {
                Label("\(departure.line) → \(departure.destination) anpinnen", systemImage: "pin")
            }
        }
        Button {
            Task {
                let route = await model.route(for: departure)
                await model.startCheckIn(departure, route: route)
            }
        } label: {
            Label("Einchecken", systemImage: "figure.walk.arrival")
        }
        .disabled(departure.isCancelled)
        Button {
            Task { await model.toggleTracking(departure) }
        } label: {
            Label(model.isTracking(departure) ? "Verfolgen beenden" : "Live verfolgen", systemImage: "iphone.gen3.radiowaves.left.and.right")
        }
        Button {
            model.alarmDraft = model.draftAlarm(kind: .departure, departure: departure)
        } label: {
            Label("Abfahrts-Wecker", systemImage: "alarm")
        }
        .disabled(departure.isCancelled)
        Button {
            model.alarmDraft = model.draftAlarm(kind: .leave, departure: departure)
        } label: {
            Label("Losgeh-Wecker", systemImage: "figure.walk.departure")
        }
        .disabled(departure.isCancelled)
        ShareLink(item: departure.shareText) {
            Label("Teilen", systemImage: "square.and.arrow.up")
        }
    }
}
