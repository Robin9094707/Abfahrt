import CoreLocation
import MapKit
import SwiftUI
import UIKit

struct NearbyView: View {
    @Environment(AbfahrtModel.self) private var model
    @State private var showMap = false
    @State private var selectedStop: TransitStop?
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        NavigationStack {
            ZStack {
                AbfahrtBackground()
                ScrollView {
                    LazyVStack(spacing: 14) {
                        hero
                        controls
                        content
                        attribution
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
                .refreshable { await model.refreshNearby(forceLocation: true) }
            }
            .navigationTitle("Abfahrt")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.refreshNearby(forceLocation: true) }
                    } label: {
                        if model.isLoadingNearby {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Abfahrten aktualisieren")
                }
            }
            .navigationDestination(for: TransitStop.self) { stop in
                StopDetailView(stop: stop)
            }
            .sheet(item: $selectedStop) { stop in
                NavigationStack { StopDetailView(stop: stop) }
                    .environment(model)
            }
            .task {
                showMap = model.settings.showMapByDefault
                if model.nearbyStops.isEmpty { await model.refreshNearby() }
            }
            .onChange(of: model.nearbyStops) { _, stops in
                if let coordinate = stops.first?.coordinate {
                    camera = .region(
                        MKCoordinateRegion(
                            center: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude),
                            latitudinalMeters: max(model.settings.nearbyRadius * 2.4, 800),
                            longitudinalMeters: max(model.settings.nearbyRadius * 2.4, 800)
                        )
                    )
                }
            }
        }
    }

    private var hero: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Was fährt als Nächstes?")
                            .font(.title2.bold())
                        Text("Live-Abfahrten rund um deinen Standort")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    LivePulse()
                }

                HStack(spacing: 12) {
                    stat(value: "\(model.nearbyStops.count)", label: "Haltestellen", symbol: "mappin.and.ellipse")
                    Divider().frame(height: 36)
                    stat(value: radiusText, label: "Radius", symbol: "scope")
                    Divider().frame(height: 36)
                    stat(value: model.lastNearbyRefresh?.formatted(date: .omitted, time: .shortened) ?? "–", label: "Stand", symbol: "clock")
                }
            }
        }
        .padding(.top, 4)
    }

    private var controls: some View {
        GlassCard(padding: 10) {
            HStack(spacing: 8) {
                Picker("Darstellung", selection: $showMap) {
                    Label("Liste", systemImage: "list.bullet").tag(false)
                    Label("Karte", systemImage: "map.fill").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: showMap) { _, value in
                    model.settings.showMapByDefault = value
                    model.saveSettings()
                }

                Menu {
                    ForEach([250, 500, 750, 1_000, 1_500, 2_000, 3_000], id: \.self) { radius in
                        Button {
                            model.settings.nearbyRadius = Double(radius)
                            model.saveSettings()
                            Task { await model.refreshNearby(forceLocation: true) }
                        } label: {
                            if Int(model.settings.nearbyRadius) == radius {
                                Label(distance(radius), systemImage: "checkmark")
                            } else {
                                Text(distance(radius))
                            }
                        }
                    }
                } label: {
                    Label(radiusText, systemImage: "scope")
                        .font(.subheadline.bold())
                }
                .buttonStyle(.glass)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.locationService.authorizationStatus {
        case .denied, .restricted:
            PermissionCard(
                title: "Standort erlauben",
                message: "Für Haltestellen in deiner Nähe benötigt Abfahrt einmalig den Standortzugriff. Alternativ kannst du jederzeit über Suchen eine Haltestelle öffnen.",
                symbol: "location.slash.fill",
                buttonTitle: "iOS-Einstellungen öffnen"
            ) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }

        default:
            if model.isLoadingNearby && model.nearbyStops.isEmpty {
                loading
            } else if let error = model.nearbyError, model.nearbyStops.isEmpty {
                errorCard(error)
            } else if model.nearbyStops.isEmpty {
                EmptyGlassState(
                    title: "Keine Haltestelle gefunden",
                    message: "Vergrößere den Radius oder aktualisiere deinen Standort.",
                    symbol: "mappin.slash"
                )
            } else if showMap {
                map
            } else {
                stopList
            }
        }
    }

    private var loading: some View {
        GlassCard {
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.cyan)
                Text("Haltestellen und Live-Abfahrten werden geladen …")
                    .font(.headline)
                Text("VRR OpenService")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
        }
    }

    private func errorCard(_ error: String) -> some View {
        GlassCard {
            VStack(spacing: 13) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text("Live-Daten nicht erreichbar").font(.headline)
                Text(error).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Erneut versuchen") { Task { await model.refreshNearby(forceLocation: true) } }
                    .buttonStyle(.glassProminent)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var stopList: some View {
        LazyVStack(spacing: 12) {
            ForEach(model.nearbyStops) { stop in
                NavigationLink(value: stop) {
                    StopCard(
                        stop: stop,
                        departures: model.nearbyPreviews[stop.id] ?? [],
                        isFavorite: model.isFavorite(stop)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()
            ForEach(model.nearbyStops) { stop in
                if let coordinate = stop.coordinate {
                    Annotation(stop.name, coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)) {
                        Button { selectedStop = stop } label: {
                            VStack(spacing: 3) {
                                Image(systemName: "tram.fill")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.cyan.gradient, in: .circle)
                                    .shadow(radius: 4, y: 2)
                                Text(stop.name)
                                    .font(.caption2.bold())
                                    .lineLimit(1)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(.ultraThinMaterial, in: .capsule)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls {
            MapCompass()
            MapUserLocationButton()
            MapScaleView()
        }
        .frame(height: 500)
        .clipShape(.rect(cornerRadius: 26))
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .accessibilityLabel("Karte mit \(model.nearbyStops.count) Haltestellen")
    }

    private var attribution: some View {
        Text("Fahrplan- und Echtzeitdaten: Verkehrsverbund Rhein-Ruhr · Angaben ohne Gewähr")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
    }

    private func stat(value: String, label: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(value, systemImage: symbol).font(.subheadline.bold())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var radiusText: String { distance(Int(model.settings.nearbyRadius)) }
    private func distance(_ meters: Int) -> String {
        meters >= 1_000 ? String(format: "%.1f km", Double(meters) / 1_000) : "\(meters) m"
    }
}

