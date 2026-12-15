import SwiftUI

/// Übersicht aller angepinnten Linien (je Richtung) und Lieblingshaltestellen.
struct MineView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let checkIn = model.checkIn {
                            tripCard(checkIn)
                        }
                        if model.favoriteLines.isEmpty && model.favoriteStops.isEmpty {
                            emptyState
                        } else {
                            pinnedLines
                            favoriteStops
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .refreshable { await model.refreshMine() }
            }
            .navigationTitle("Meine Linien")
            .appDestinations()
        }
        .task {
            while !Task.isCancelled {
                if scenePhase == .active, model.myStops.contains(where: { model.isBoardStale($0) }) {
                    await model.refreshMine()
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: Fahrt

    private func tripCard(_ checkIn: CheckIn) -> some View {
        Button {
            model.showTrip = true
        } label: {
            HStack(spacing: 14) {
                LineBadge(line: checkIn.departure.line, mode: checkIn.departure.mode, size: .large)
                VStack(alignment: .leading, spacing: 3) {
                    Text("EINGECHECKT")
                        .font(.caption2.weight(.heavy))
                        .tracking(1)
                        .foregroundStyle(checkIn.departure.mode.tint)
                    Text(checkIn.departure.destination).font(.headline).lineLimit(1)
                    if let target = checkIn.targetStop, let arrival = target.arrival {
                        Text("Ankunft \(target.name) · \(Formatting.clock(arrival))")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(16)
        }
        .buttonStyle(.plain)
        .glassCard(cornerRadius: 26, tint: checkIn.departure.mode.tint, interactive: true)
    }

    // MARK: Angepinnte Linien

    @ViewBuilder
    private var pinnedLines: some View {
        let groups = groupedFavorites
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Angepinnt", symbol: "pin.fill", detail: "\(model.favoriteLines.count) Linien")
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        NavigationLink(value: group.stop) {
                            HStack {
                                Image(systemName: "mappin.circle.fill").foregroundStyle(Palette.accent)
                                Text(group.stop.name).font(.subheadline.weight(.bold))
                                if let distance = distance(to: group.stop) {
                                    Text("· \(distance)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                LiveBadge(date: model.board(for: group.stop).updatedAt)
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 4)

                        ForEach(group.lines) { favorite in
                            let departures = model.board(for: group.stop).departures.filter { favorite.matches($0) }
                            PinnedLineRow(favorite: favorite, departures: Array(departures.prefix(3)))
                                .contextMenu {
                                    Button(role: .destructive) {
                                        withAnimation(.smooth) { model.unpin(favorite) }
                                    } label: {
                                        Label("Lösen", systemImage: "pin.slash")
                                    }
                                }
                            if favorite.id != group.lines.last?.id { Divider().opacity(0.5) }
                        }
                    }
                    .cardPadding()
                    .glassCard()
                    .scrollTransition(.animated.threshold(.visible(0.2))) { view, phase in
                        view.opacity(phase.isIdentity ? 1 : 0.5).scaleEffect(phase.isIdentity ? 1 : 0.97)
                    }
                }
            }
        }
    }

    private struct StopGroup: Identifiable {
        var stop: Stop
        var lines: [FavoriteLine]
        var id: String { stop.id }
    }

    private var groupedFavorites: [StopGroup] {
        var order: [String] = []
        var map: [String: StopGroup] = [:]
        for favorite in model.favoriteLines {
            if map[favorite.stop.id] == nil {
                order.append(favorite.stop.id)
                map[favorite.stop.id] = StopGroup(stop: favorite.stop, lines: [])
            }
            map[favorite.stop.id]?.lines.append(favorite)
        }
        let groups = order.compactMap { map[$0] }
        guard let point = model.location.point else { return groups }
        // Nächste Haltestelle zuerst
        return groups.sorted {
            ($0.stop.coordinate.map { point.distance(to: $0) } ?? .infinity)
                < ($1.stop.coordinate.map { point.distance(to: $0) } ?? .infinity)
        }
    }

    // MARK: Favoriten-Haltestellen

    @ViewBuilder
    private var favoriteStops: some View {
        if !model.favoriteStops.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Haltestellen", symbol: "star.fill")
                ForEach(model.favoriteStops) { stop in
                    NavigationLink(value: stop) {
                        StopPreviewCard(stop: liveStop(stop))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            model.toggleFavorite(stop)
                        } label: {
                            Label("Entfernen", systemImage: "star.slash")
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            StateCard(
                symbol: "pin.circle.fill",
                title: "Pinne deine Linien an",
                message: "Halte eine Abfahrt gedrückt oder öffne sie und tippe auf „Anpinnen“. Abfahrt merkt sich die Linie nur in dieser Richtung – an genau dieser Haltestelle."
            )
            VStack(alignment: .leading, spacing: 12) {
                tip("hand.tap.fill", "Abfahrt gedrückt halten → Anpinnen")
                tip("arrow.left.arrow.right", "Jede Richtung wird separat gemerkt")
                tip("square.grid.2x2.fill", "Auch als Widget auf dem Home-Bildschirm")
            }
            .cardPadding()
            .glassCard()
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Palette.accent)
        }
    }

    private func distance(to stop: Stop) -> String? {
        guard let point = model.location.point, let coordinate = stop.coordinate else { return nil }
        return Formatting.distance(point.distance(to: coordinate))
    }

    private func liveStop(_ stop: Stop) -> Stop {
        var copy = stop
        if let point = model.location.point, let coordinate = stop.coordinate {
            copy.distance = point.distance(to: coordinate)
        }
        return copy
    }
}
