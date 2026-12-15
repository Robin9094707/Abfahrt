import MapKit
import SwiftUI

/// Abfahrtstafel einer beliebigen Haltestelle (aus Suche, Karte oder Favoriten).
struct StopView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let stop: Stop

    var body: some View {
        ZStack {
            AmbientBackground(tint: stop.primaryMode.tint)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StopHeader(stop: liveStop)
                    StopMessagesBanner(stop: stop)
                    StopMiniMap(stop: liveStop)
                    BoardSection(stop: stop)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await model.loadBoard(for: stop) }
        }
        .navigationTitle(stop.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: stop.id) {
            model.remember(stop)
            while !Task.isCancelled {
                if scenePhase == .active, model.isBoardStale(stop) {
                    await model.loadBoard(for: stop)
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// Haltestelle mit aktueller Entfernung zum Standort.
    private var liveStop: Stop {
        var copy = stop
        if let point = model.location.point, let coordinate = stop.coordinate {
            copy.distance = point.distance(to: coordinate)
        }
        return copy
    }
}

/// Kleine Karte mit allen Steigen der Haltestelle.
struct StopMiniMap: View {
    @Environment(AppModel.self) private var model
    let stop: Stop
    @State private var walkTarget: WalkTarget?

    var body: some View {
        if let coordinate = stop.coordinate {
            let platforms = uniquePlatforms
            Map(initialPosition: .region(MKCoordinateRegion(
                center: coordinate.clCoordinate,
                latitudinalMeters: 320,
                longitudinalMeters: 320
            ))) {
                UserAnnotation()
                if platforms.isEmpty {
                    Marker(stop.name, systemImage: stop.primaryMode.symbol, coordinate: coordinate.clCoordinate)
                        .tint(stop.primaryMode.tint)
                }
                ForEach(platforms) { platform in
                    if let point = platform.coordinate {
                        Annotation(platform.label, coordinate: point.clCoordinate) {
                            Button {
                                walkTarget = WalkTarget(title: "\(platform.word) \(platform.label)", subtitle: stop.name, coordinate: point)
                            } label: {
                                Text(platform.label)
                                    .font(.caption.weight(.heavy))
                                    .fontDesign(.rounded)
                                    .foregroundStyle(.white)
                                    .frame(minWidth: 26, minHeight: 26)
                                    .padding(.horizontal, 3)
                                    .background(platform.tint.gradient, in: .capsule)
                                    .overlay(Capsule().stroke(.white, lineWidth: 2))
                                    .shadow(radius: 3, y: 1)
                            }
                            .buttonStyle(.plain)
                        }
                        .annotationTitles(.hidden)
                    }
                }
            }
            .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
            .frame(height: 190)
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if !platforms.isEmpty {
                    Label("Steig antippen für Fußweg", systemImage: "hand.tap.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                        .padding(10)
                }
            }
            .sheet(item: $walkTarget) { target in
                WalkingRouteView(title: target.title, subtitle: target.subtitle, coordinate: target.coordinate)
                    .environment(model)
            }
        }
    }

    private struct PlatformPoint: Identifiable {
        var id: String { label }
        var label: String
        var word: String
        var coordinate: GeoPoint?
        var tint: Color
    }

    private var uniquePlatforms: [PlatformPoint] {
        var seen = Set<String>()
        var result: [PlatformPoint] = []
        for departure in model.board(for: stop).departures {
            guard let platform = departure.platform, platform.coordinate != nil,
                  seen.insert(platform.label).inserted else { continue }
            result.append(PlatformPoint(label: platform.label, word: departure.mode.platformWord, coordinate: platform.coordinate, tint: departure.mode.tint))
        }
        return result
    }
}

struct WalkTarget: Identifiable {
    var id: String { "\(coordinate.latitude),\(coordinate.longitude)" }
    var title: String
    var subtitle: String?
    var coordinate: GeoPoint
}

extension GeoPoint {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

// MARK: - Fußweg zum Steig

struct WalkingRouteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    var subtitle: String?
    let coordinate: GeoPoint

    @State private var route: MKRoute?
    @State private var position: MapCameraPosition = .automatic
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Map(position: $position) {
                    UserAnnotation()
                    Marker(title, systemImage: "signpost.right.fill", coordinate: coordinate.clCoordinate)
                        .tint(Palette.accent)
                    if let route {
                        MapPolyline(route.polyline)
                            .stroke(Palette.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round, dash: [1, 10]))
                    }
                }
                .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                }
                .ignoresSafeArea(edges: .bottom)

                infoPanel
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Schließen")
                }
            }
            .task { await calculate() }
        }
        .presentationDetents([.large])
    }

    private var infoPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "figure.walk")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(Palette.accent.gradient, in: .circle)
                    .symbolEffect(.bounce, value: route != nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let route {
                        Text("\(max(1, Int((route.expectedTravelTime / 60).rounded()))) Min · \(Formatting.distance(route.distance)) zu Fuß")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                    } else if failed {
                        Text(directDistanceText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Route wird berechnet …").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            Button {
                openInMaps()
            } label: {
                Label("In Apple Karten starten", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.accent)
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var directDistanceText: String {
        guard let point = model.location.point else { return "Luftlinie unbekannt" }
        return "\(Formatting.distance(point.distance(to: coordinate))) Luftlinie"
    }

    private func calculate() async {
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = destinationItem
        request.transportType = .walking
        do {
            let response = try await MKDirections(request: request).calculate()
            withAnimation(.smooth) {
                route = response.routes.first
                if let rect = route?.polyline.boundingMapRect {
                    position = .rect(rect.insetBy(dx: -rect.size.width * 0.35 - 150, dy: -rect.size.height * 0.6 - 250))
                }
            }
        } catch {
            failed = true
            position = .region(MKCoordinateRegion(center: coordinate.clCoordinate, latitudinalMeters: 500, longitudinalMeters: 500))
        }
    }

    private var destinationItem: MKMapItem {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate.clCoordinate))
        item.name = [subtitle, title].compactMap { $0 }.joined(separator: " – ")
        return item
    }

    private func openInMaps() {
        destinationItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}
