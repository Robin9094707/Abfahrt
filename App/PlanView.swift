import SwiftUI

/// Tab „Route“: Von A nach B mit Bus, Bahn, Zug und zu Fuß.
struct PlanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    private enum Field: Identifiable {
        case origin, destination
        var id: Int { self == .origin ? 0 : 1 }
    }

    private enum TimeMode: Hashable { case now, departure, arrival }

    @State private var editing: Field?
    @State private var showOptions = false
    @State private var placeToSave: Place?
    @State private var timeMode: TimeMode = .now
    @State private var pickedDate = Date()

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if model.navigation != nil { activeNavigationCard }
                        plannerCard
                        savedPlacesRow
                        results
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
                .refreshable { await model.planTrips() }
            }
            .navigationTitle("Route")
            .navigationDestination(for: Journey.self) { journey in
                JourneyDetailView(journey: journey)
            }
            .appDestinations()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showOptions = true
                    } label: {
                        Image(systemName: model.tripOptions.isDefault ? "slider.horizontal.3" : "slider.horizontal.3")
                            .overlay(alignment: .topTrailing) {
                                if !model.tripOptions.isDefault {
                                    Circle().fill(Palette.delay).frame(width: 8, height: 8).offset(x: 4, y: -3)
                                }
                            }
                    }
                    .accessibilityLabel("Verkehrsmittel und Optionen")
                }
            }
            .sheet(item: $editing) { field in
                PlaceSearchView(title: field == .origin ? "Start" : "Ziel", allowsCurrentLocation: true) { place in
                    if field == .origin { model.planOrigin = place } else { model.planDestination = place }
                    model.rememberPlace(place)
                    Task { await model.planTrips() }
                }
                .environment(model)
            }
            .sheet(isPresented: $showOptions) {
                TripOptionsView { Task { await model.planTrips() } }
                    .environment(model)
            }
            .sheet(item: $placeToSave) { place in
                SavePlaceSheet(place: place).environment(model)
            }
        }
        .task {
            // Ergebnisse live halten.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if scenePhase == .active, model.selectedTab == .route, model.planDestination != nil, !model.planLoading, timeMode == .now {
                    await model.planTrips()
                }
            }
        }
    }

    // MARK: Laufende Navigation

    private var activeNavigationCard: some View {
        Button {
            model.showNavigation = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "location.north.line.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Palette.accent.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Navigation läuft").font(.headline)
                    Text("\(model.navigation?.destination.name ?? "") · an \(model.navState?.arrivalETA.map(Formatting.clock) ?? model.navigation?.journey.arrival.map(Formatting.clock) ?? "–")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .glassCard(cornerRadius: 22, tint: Palette.accent)
        }
        .buttonStyle(.pressable)
    }

    // MARK: Start & Ziel

    private var plannerCard: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    placeButton(model.planOrigin, placeholder: "Start", field: .origin, dot: Color.blue)
                    Divider().padding(.leading, 34)
                    placeButton(model.planDestination, placeholder: "Wohin?", field: .destination, dot: Color.red)
                }
                Button {
                    withAnimation(.snappy) { model.swapPlanPlaces() }
                    Task { await model.planTrips() }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.pressable)
                .disabled(model.planDestination == nil)
                .accessibilityLabel("Start und Ziel tauschen")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            Divider().opacity(0.5)

            HStack(spacing: 10) {
                Picker("Zeit", selection: $timeMode) {
                    Text("Jetzt").tag(TimeMode.now)
                    Text("Abfahrt").tag(TimeMode.departure)
                    Text("Ankunft").tag(TimeMode.arrival)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
                if timeMode != .now {
                    DatePicker("", selection: $pickedDate, in: Date().addingTimeInterval(-6 * 3_600)...)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .glassCard(cornerRadius: 24)
        .onChange(of: timeMode) { applyTime() }
        .onChange(of: pickedDate) { applyTime() }
    }

    private func applyTime() {
        model.planDate = timeMode == .now ? nil : pickedDate
        model.planArriveBy = timeMode == .arrival
        if model.planDestination != nil { Task { await model.planTrips() } }
    }

    private func placeButton(_ place: Place?, placeholder: String, field: Field, dot: Color) -> some View {
        Button {
            editing = field
        } label: {
            HStack(spacing: 12) {
                Image(systemName: place?.symbol ?? (field == .origin ? "circle.fill" : "mappin"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(dot)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(place?.name ?? placeholder)
                        .font(.body.weight(place == nil ? .regular : .semibold))
                        .foregroundStyle(place == nil ? .secondary : .primary)
                        .lineLimit(1)
                    if let subtitle = place?.subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let place, place.kind != .currentLocation {
                Button("Als Favorit speichern", systemImage: "star") { placeToSave = place }
            }
        }
    }

    // MARK: Favoriten

    @ViewBuilder
    private var savedPlacesRow: some View {
        let recents = model.recentPlaces.filter { recent in !model.savedPlaces.contains { $0.place.id == recent.id } }.prefix(4)
        if !model.savedPlaces.isEmpty || !recents.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.savedPlaces) { saved in
                        chip(saved.label, symbol: saved.symbol, place: saved.place, saved: true)
                    }
                    ForEach(Array(recents)) { place in
                        chip(place.name, symbol: "clock.arrow.circlepath", place: place, saved: false)
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func chip(_ title: String, symbol: String, place: Place, saved: Bool) -> some View {
        Button {
            model.plan(to: place)
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .chipBackground(selected: model.planDestination?.id == place.id)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button("Direkt navigieren", systemImage: "location.north.line.fill") {
                Task { await model.navigateDirectly(to: place) }
            }
            if saved {
                if let item = model.savedPlaces.first(where: { $0.place.id == place.id }) {
                    Button("Bearbeiten", systemImage: "pencil") { placeToSave = place }
                    Button("Entfernen", systemImage: "trash", role: .destructive) { model.deleteSavedPlace(item) }
                }
            } else {
                Button("Als Favorit speichern", systemImage: "star") { placeToSave = place }
            }
        }
    }

    // MARK: Ergebnisse

    @ViewBuilder
    private var results: some View {
        if model.planDestination == nil {
            StateCard(
                symbol: "point.topleft.down.to.point.bottomright.curvepath.fill",
                title: "Wohin soll's gehen?",
                message: "Adresse, Haltestelle oder Ort eingeben – Abfahrt plant mit Bus, Bahn, Zug und Fußwegen in Echtzeit und navigiert dich live bis zur Tür.",
                actionTitle: "Ziel eingeben",
                action: { editing = .destination }
            )
        } else if model.planLoading && model.planResults.isEmpty {
            VStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { _ in SkeletonRow().glassCard(cornerRadius: 22) }
            }
        } else if let error = model.planError, model.planResults.isEmpty {
            StateCard(
                symbol: "exclamationmark.magnifyingglass",
                title: "Keine Verbindung",
                message: error,
                tint: Palette.delay,
                actionTitle: "Erneut suchen",
                action: { Task { await model.planTrips() } },
                secondaryTitle: model.tripOptions.isDefault ? nil : "Optionen",
                secondaryAction: model.tripOptions.isDefault ? nil : ({ showOptions = true } as () -> Void)
            )
        } else {
            VStack(spacing: 12) {
                HStack {
                    SectionTitle(title: "Verbindungen", symbol: "arrow.triangle.turn.up.right.diamond.fill")
                    if model.planLoading { ProgressView().controlSize(.small) }
                }
                moreButton(later: false)
                ForEach(model.planResults) { journey in
                    NavigationLink(value: journey) {
                        JourneyCard(journey: journey, highlight: highlight(for: journey))
                    }
                    .buttonStyle(.pressable)
                    .contextMenu {
                        Button("Navigation starten", systemImage: "location.north.line.fill") {
                            Task { await model.startNavigation(journey) }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                moreButton(later: true)
            }
            .animation(.snappy, value: model.planResults.map(\.id))
        }
    }

    private func highlight(for journey: Journey) -> String? {
        let candidates = model.planResults.filter { !$0.hasBrokenConnection && ($0.departure ?? .distantPast) > Date().addingTimeInterval(-60) }
        if Journey.recommended(in: candidates, options: model.tripOptions, now: Date(),
                               arriveBy: model.planArriveBy ? model.planDate : nil)?.id == journey.id {
            return "Empfohlen"
        }
        if let fastest = candidates.min(by: { $0.duration < $1.duration }), fastest.id == journey.id, candidates.count > 1 { return "Am schnellsten" }
        if let earliest = candidates.min(by: { ($0.arrival ?? .distantFuture) < ($1.arrival ?? .distantFuture) }), earliest.id == journey.id, candidates.count > 1 {
            return "Früheste Ankunft"
        }
        return nil
    }

    private func moreButton(later: Bool) -> some View {
        Button {
            Task { await model.loadMoreTrips(later: later) }
        } label: {
            HStack {
                Image(systemName: later ? "chevron.down" : "chevron.up")
                Text(later ? "Spätere Verbindungen" : "Frühere Verbindungen")
                if model.planLoadingMore { ProgressView().controlSize(.mini) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }
}
