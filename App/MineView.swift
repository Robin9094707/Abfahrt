import SwiftUI

/// Übersicht aller angepinnten Linien (je Richtung) und Lieblingshaltestellen.
struct MineView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var showEditor = false

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        quickActions
                        if let checkIn = model.checkIn {
                            tripCard(checkIn)
                        }
                        alarmsSection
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
            .safeAreaInset(edge: .bottom) { NavigationPill() }
            .navigationTitle("Meine")
            .appDestinations()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Bearbeiten") { showEditor = true }
                        .disabled(model.favoriteLines.isEmpty && model.favoriteStops.isEmpty && model.alarms.isEmpty)
                }
            }
            .sheet(isPresented: $showEditor) {
                MineEditor().environment(model)
            }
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
        .buttonStyle(.pressable)
        .glassCard(cornerRadius: 26, tint: checkIn.departure.mode.tint)
    }

    // MARK: Schnellzugriff

    private var quickActions: some View {
        HStack(spacing: 10) {
            quickAction("Bus planen", symbol: "calendar.badge.clock", tint: Palette.accent) {
                model.showAlarmPlanner = true
            }
            let count = model.relevantMessages.count
            quickAction(count == 0 ? "Meldungen" : "\(count) Meldungen", symbol: "exclamationmark.bubble.fill", tint: count == 0 ? .secondary : Palette.delay) {
                model.showMessages = true
            }
            quickAction("Hier", symbol: "location.fill", tint: Palette.live) {
                model.selectedTab = .here
            }
        }
    }

    private func quickAction(_ title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
        .buttonStyle(.pressable)
    }

    // MARK: Wecker

    @ViewBuilder
    private var alarmsSection: some View {
        let active = model.activeAlarms.filter { $0.kind != .exit }
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Wecker", symbol: "alarm.fill", detail: active.isEmpty ? nil : "\(active.count) aktiv")
            VStack(spacing: 0) {
                if active.isEmpty {
                    Text("Stelle einen Wecker für einen bestimmten Bus – Abfahrt berechnet deinen Fußweg, achtet auf Verspätungen und weckt dich rechtzeitig.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                ForEach(active) { alarm in
                    Button {
                        model.alarmDraft = AlarmDraft(alarm: alarm, isNew: false)
                    } label: {
                        AlarmRow(alarm: alarm)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            withAnimation(.smooth) { model.deleteAlarm(alarm) }
                        } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                    }
                    Divider().opacity(0.4)
                }
                Button {
                    model.showAlarmPlanner = true
                } label: {
                    Label("Neuen Wecker planen", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.accent)
            }
            .cardPadding()
            .glassCard()
        }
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
                    .buttonStyle(.pressable)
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

// MARK: - Bearbeiten

/// Alles an einem Ort bearbeiten: Reihenfolge, Löschen.
struct MineEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !model.alarms.isEmpty {
                    Section("Wecker") {
                        ForEach(model.alarms.sorted { ($0.fireDate ?? .distantFuture) < ($1.fireDate ?? .distantFuture) }) { alarm in
                            AlarmRow(alarm: alarm)
                        }
                        .onDelete { offsets in
                            let sorted = model.alarms.sorted { ($0.fireDate ?? .distantFuture) < ($1.fireDate ?? .distantFuture) }
                            for index in offsets { model.deleteAlarm(sorted[index], silent: true) }
                        }
                        if model.alarms.contains(where: { !$0.isActive() }) {
                            Button("Erledigte Wecker entfernen") { model.clearFiredAlarms() }
                        }
                    }
                }
                if !model.favoriteLines.isEmpty {
                    Section("Angepinnte Linien") {
                        ForEach(model.favoriteLines) { favorite in
                            HStack(spacing: 10) {
                                LineBadge(line: favorite.line, mode: favorite.mode, size: .small)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("→ \(favorite.destination)").font(.subheadline.weight(.semibold))
                                    Text(favorite.stop.name).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { model.favoriteLines.remove(atOffsets: $0); model.saveFavorites() }
                        .onMove { model.favoriteLines.move(fromOffsets: $0, toOffset: $1); model.saveFavorites() }
                    }
                }
                if !model.favoriteStops.isEmpty {
                    Section("Haltestellen") {
                        ForEach(model.favoriteStops) { stop in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(stop.name).font(.subheadline.weight(.semibold))
                                if let subtitle = stop.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .onDelete { model.favoriteStops.remove(atOffsets: $0); model.saveFavorites() }
                        .onMove { model.favoriteStops.move(fromOffsets: $0, toOffset: $1); model.saveFavorites() }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("Bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}
