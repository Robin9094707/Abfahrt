import MapKit
import SwiftUI

/// Karte mit allen Haltestellen im sichtbaren Bereich.
struct MapExplorerView: View {
    @Environment(AppModel.self) private var model

    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.4556, longitude: 7.0116), latitudinalMeters: 6_000, longitudinalMeters: 6_000)
    )
    @State private var centeredOnUser = false
    @State private var stops: [Stop] = []
    @State private var selected: Stop?
    @State private var loadedCenter: GeoPoint?
    @State private var isLoading = false
    @State private var visibleSpan: Double = 0.01

    var body: some View {
        NavigationStack {
            Map(position: $position, selection: $selected) {
                UserAnnotation()
                ForEach(stops) { stop in
                    if let coordinate = stop.coordinate {
                        Annotation(stop.name, coordinate: coordinate.clCoordinate, anchor: .bottom) {
                            StopPin(stop: stop, isSelected: selected?.id == stop.id, compact: visibleSpan > 0.03)
                        }
                        .annotationTitles(visibleSpan < 0.012 ? .automatic : .hidden)
                        .tag(stop)
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapPitchToggle()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                visibleSpan = context.region.span.latitudeDelta
                let center = GeoPoint(context.region.center)
                guard context.region.span.latitudeDelta < 0.08 else { return }
                if let loadedCenter, loadedCenter.distance(to: center) < radius(for: context.region) * 0.5 { return }
                Task { await load(around: center, radius: radius(for: context.region)) }
            }
            .overlay(alignment: .top) { statusCapsule }
            .navigationTitle("Karte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(item: $selected) { stop in
                NavigationStack {
                    StopView(stop: stop)
                        .appDestinations()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { selected = nil } label: { Image(systemName: "xmark") }
                            }
                        }
                }
                .alarmEditorHost()
                .environment(model)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
            .sensoryFeedback(.selection, trigger: selected?.id)
            .task {
                if stops.isEmpty { stops = model.nearbyStops }
                centerOnUser(animated: false)
            }
            .onChange(of: model.location.point == nil) { _, missing in
                if !missing, !centeredOnUser { centerOnUser(animated: true) }
            }
            .onChange(of: model.selectedTab) { _, tab in
                if tab == .map { centerOnUser(animated: true) }
            }
        }
    }

    private var statusCapsule: some View {
        Group {
            if isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Haltestellen werden geladen …")
                }
            } else if visibleSpan >= 0.08 {
                Label("Hineinzoomen, um Haltestellen zu sehen", systemImage: "plus.magnifyingglass")
            } else {
                Label("\(stops.count) Haltestellen", systemImage: "mappin.and.ellipse")
            }
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .capsule)
        .padding(.top, 8)
        .animation(.smooth, value: isLoading)
    }

    /// Zoomt auf den eigenen Standort (ca. 1,5 km Ausschnitt) und lädt die Haltestellen dort.
    private func centerOnUser(animated: Bool) {
        guard let point = model.location.point else {
            model.location.start()
            return
        }
        centeredOnUser = true
        let region = MKCoordinateRegion(center: point.clCoordinate, latitudinalMeters: 1_500, longitudinalMeters: 1_500)
        if animated {
            withAnimation(.smooth(duration: 0.8)) { position = .region(region) }
        } else {
            position = .region(region)
        }
        if loadedCenter.map({ $0.distance(to: point) > 400 }) ?? true {
            Task { await load(around: point, radius: 1_200) }
        }
    }

    private func radius(for region: MKCoordinateRegion) -> Double {
        min(2_500, max(400, region.span.latitudeDelta * 111_000 * 0.7))
    }

    private func load(around center: GeoPoint, radius: Double) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let found = try await model.client.nearbyStops(around: center, radius: radius, limit: 80)
            loadedCenter = center
            var merged = Dictionary(uniqueKeysWithValues: stops.map { ($0.id, $0) })
            for stop in found { merged[stop.id] = stop }
            var all = Array(merged.values)
            if all.count > 250 {
                all.sort { ($0.coordinate.map { center.distance(to: $0) } ?? .infinity) < ($1.coordinate.map { center.distance(to: $0) } ?? .infinity) }
                all = Array(all.prefix(250))
            }
            withAnimation(.smooth) { stops = all }
        } catch {
            DebugLogger.shared.log("Map load error: \(error)")
        }
    }
}

private struct StopPin: View {
    let stop: Stop
    let isSelected: Bool
    let compact: Bool

    var body: some View {
        let mode = stop.primaryMode
        Image(systemName: mode.symbol)
            .font(.system(size: compact ? 9 : (isSelected ? 18 : 13), weight: .bold))
            .foregroundStyle(.white)
            .frame(width: compact ? 18 : (isSelected ? 44 : 30), height: compact ? 18 : (isSelected ? 44 : 30))
            .background(mode.tint.gradient, in: .circle)
            .overlay(Circle().stroke(.white, lineWidth: isSelected ? 3 : 2))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
            .animation(.spring(duration: 0.35, bounce: 0.4), value: isSelected)
    }
}
