import MapKit
import SwiftUI

struct StopDetailView: View {
    @Environment(AbfahrtModel.self) private var model
    let stop: TransitStop

    @State private var departures: [Departure] = []
    @State private var selectedMode: TransitMode?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showMap = false

    var body: some View {
        ZStack {
            AbfahrtBackground()
            ScrollView {
                LazyVStack(spacing: 14) {
                    stationHeader
                    if showMap, let coordinate = stop.coordinate { stationMap(coordinate) }
                    filters
                    board
                    Text("Automatische Aktualisierung alle \(model.settings.refreshInterval) Sekunden · VRR OpenService")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 24)
                }
                .padding(.horizontal, 16)
            }
            .refreshable { await reload() }
        }
        .navigationTitle(stop.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task(id: stop.id) {
            model.remember(stop)
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: UInt64(max(15, model.settings.refreshInterval)) * 1_000_000_000)
            }
        }
        .alert("Live-Daten", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "Unbekannter Fehler") }
    }

    private var stationHeader: some View {
        GlassCard {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 17)
                        .fill(Color.cyan.opacity(0.16))
                        .frame(width: 56, height: 56)
                    Image(systemName: "tram.fill")
                        .font(.title2)
                        .foregroundStyle(.cyan)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(stop.name).font(.title2.bold())
                    if let locality = stop.locality, !stop.name.contains(locality) {
                        Label(locality, systemImage: "building.2")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        LivePulse()
                        if let distance = stop.shortDistance {
                            Label(distance, systemImage: "figure.walk")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Button { showMap.toggle() } label: {
                    Image(systemName: showMap ? "map.fill" : "map")
                }
                .buttonStyle(.glass)
                .disabled(stop.coordinate == nil)
            }
        }
    }

    private func stationMap(_ coordinate: TransitCoordinate) -> some View {
        Map(initialPosition: .region(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude),
                latitudinalMeters: 650,
                longitudinalMeters: 650
            )
        )) {
            Marker(stop.name, systemImage: "tram.fill", coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))
                .tint(.cyan)
        }
        .mapStyle(.standard(elevation: .realistic))
        .frame(height: 230)
        .clipShape(.rect(cornerRadius: 24))
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterButton(title: "Alle", symbol: "line.3.horizontal.decrease.circle", mode: nil)
                ForEach(availableModes, id: \.self) { mode in
                    filterButton(title: mode.title, symbol: mode.symbol, mode: mode)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var board: some View {
        if isLoading && departures.isEmpty {
            GlassCard {
                HStack(spacing: 12) {
                    ProgressView().tint(.cyan)
                    Text("Live-Abfahrten werden geladen …").font(.headline)
                }
            }
        } else if filteredDepartures.isEmpty {
            EmptyGlassState(
                title: "Keine Abfahrt gefunden",
                message: selectedMode == nil ? "Für diese Haltestelle liegen gerade keine Abfahrten vor." : "Für diesen Verkehrstyp gibt es aktuell keine Abfahrt.",
                symbol: "clock.badge.questionmark"
            )
        } else {
            GlassCard(padding: 0) {
                LazyVStack(spacing: 0) {
                    HStack {
                        Text("Nächste Abfahrten").font(.headline)
                        Spacer()
                        if isLoading { ProgressView().controlSize(.small) }
                        Text(Date.now, format: .dateTime.hour().minute().second())
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(16)

                    ForEach(filteredDepartures) { departure in
                        NavigationLink(value: departure) {
                            DepartureRow(departure: departure)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                        }
                        .buttonStyle(.plain)
                        if departure.id != filteredDepartures.last?.id {
                            Divider().padding(.leading, 90)
                        }
                    }
                }
            }
            .navigationDestination(for: Departure.self) { departure in
                DepartureDetailView(initialDeparture: departure)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { model.pinForWidget(stop) } label: {
                Image(systemName: model.pinnedStopID == stop.id ? "pin.fill" : "pin")
            }
            .accessibilityLabel("Als Widget-Vorschlag merken")

            Button { model.toggleFavorite(stop) } label: {
                Image(systemName: model.isFavorite(stop) ? "star.fill" : "star")
                    .foregroundStyle(model.isFavorite(stop) ? .yellow : .primary)
            }
            .accessibilityLabel(model.isFavorite(stop) ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen")
        }
    }

    private func filterButton(title: String, symbol: String, mode: TransitMode?) -> some View {
        Group {
            if selectedMode == mode {
                filterButtonContent(title: title, symbol: symbol, mode: mode)
                    .buttonStyle(.glassProminent)
            } else {
                filterButtonContent(title: title, symbol: symbol, mode: mode)
                    .buttonStyle(.glass)
            }
        }
        .tint(mode?.tintColor ?? .cyan)
    }

    private func filterButtonContent(title: String, symbol: String, mode: TransitMode?) -> some View {
        Button {
            withAnimation(.snappy) { selectedMode = mode }
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.bold())
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
    }

    private var availableModes: [TransitMode] {
        TransitMode.allCases.filter { mode in departures.contains(where: { $0.mode == mode }) }
    }

    private var filteredDepartures: [Departure] {
        guard let selectedMode else { return departures }
        return departures.filter { $0.mode == selectedMode }
    }

    private func reload() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            departures = try await model.departures(for: stop)
        } catch {
            if departures.isEmpty { errorMessage = error.localizedDescription }
            DebugLogger.shared.log("Stop detail error \(stop.id): \(error)")
        }
    }
}
