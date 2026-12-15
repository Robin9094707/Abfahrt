import MapKit
import SwiftUI

/// Vorschläge von Apple Karten (Adressen, Orte, Geschäfte).
@MainActor
@Observable
final class AppleSearchCompleter: NSObject, MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    var results: [MKLocalSearchCompletion] = []

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(_ query: String, near point: GeoPoint?) {
        if let point {
            completer.region = MKCoordinateRegion(center: point.clCoordinate, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        }
        let clean = query.trimmingCharacters(in: .whitespaces)
        if clean.count < 2 {
            results = []
            completer.cancel()
        } else {
            completer.queryFragment = clean
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = Array(completer.results.prefix(8))
        Task { @MainActor in self.results = results }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {}

    /// Löst einen Vorschlag in einen Ort mit Koordinate auf.
    static func resolve(_ completion: MKLocalSearchCompletion) async -> Place? {
        let request = MKLocalSearch.Request(completion: completion)
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        let coordinate = item.placemark.coordinate
        let point = GeoPoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let isPOI = item.pointOfInterestCategory != nil
        return .coordinate(
            point,
            name: completion.title,
            subtitle: completion.subtitle.isEmpty ? nil : completion.subtitle,
            kind: isPOI ? .poi : .address
        )
    }
}

/// Suche nach Start oder Ziel: Haltestellen, Adressen, Orte, Favoriten.
struct PlaceSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let title: String
    var allowsCurrentLocation = true
    let onPick: (Place) -> Void

    @State private var query = ""
    @State private var vrrResults: [Place] = []
    @State private var completer = AppleSearchCompleter()
    @State private var searching = false
    @State private var resolving: String?
    @State private var placeToSave: Place?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).count < 2 {
                    idleSections
                } else {
                    resultSections
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Adresse, Haltestelle oder Ort")
            .searchFocused($focused)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", systemImage: "xmark") { dismiss() }
                }
            }
            .task(id: query) { await search() }
            .onAppear { focused = true }
            .sheet(item: $placeToSave) { place in
                SavePlaceSheet(place: place).environment(model)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Ohne Suchbegriff

    @ViewBuilder
    private var idleSections: some View {
        if allowsCurrentLocation {
            Section {
                Button { pick(.currentLocation) } label: {
                    PlaceRow(place: .currentLocation, label: nil)
                }
            }
        }
        if !model.savedPlaces.isEmpty {
            Section("Favoriten") {
                ForEach(model.savedPlaces) { saved in
                    Button { pick(saved.place) } label: {
                        PlaceRow(place: saved.place, label: saved.label, symbol: saved.symbol)
                    }
                    .swipeActions {
                        Button("Löschen", systemImage: "trash", role: .destructive) { model.deleteSavedPlace(saved) }
                    }
                }
            }
        }
        if !model.recentPlaces.isEmpty {
            Section {
                ForEach(model.recentPlaces) { place in
                    resultButton(place)
                }
            } header: {
                HStack {
                    Text("Zuletzt")
                    Spacer()
                    Button("Löschen") { model.clearRecentPlaces() }.font(.caption)
                }
            }
        }
        let stops = Array(model.nearbyStops.prefix(5))
        if !stops.isEmpty {
            Section("In der Nähe") {
                ForEach(stops) { stop in
                    resultButton(.stop(stop))
                }
            }
        }
    }

    // MARK: Ergebnisse

    @ViewBuilder
    private var resultSections: some View {
        let savedMatches = model.savedPlaces.filter {
            $0.label.localizedCaseInsensitiveContains(query) || $0.place.name.localizedCaseInsensitiveContains(query)
        }
        if !savedMatches.isEmpty {
            Section("Favoriten") {
                ForEach(savedMatches) { saved in
                    Button { pick(saved.place) } label: {
                        PlaceRow(place: saved.place, label: saved.label, symbol: saved.symbol)
                    }
                }
            }
        }
        if !completer.results.isEmpty {
            Section("Adressen & Orte") {
                ForEach(completer.results, id: \.self) { completion in
                    Button {
                        Task { await pickCompletion(completion) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(completion.title).foregroundStyle(.primary)
                                if !completion.subtitle.isEmpty {
                                    Text(completion.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            if resolving == completion.title + completion.subtitle { ProgressView() }
                        }
                    }
                }
            }
        }
        let stops = vrrResults.filter { $0.kind == .stop }
        let addresses = vrrResults.filter { $0.kind != .stop }
        if !stops.isEmpty {
            Section("Haltestellen") {
                ForEach(stops) { resultButton($0) }
            }
        }
        if !addresses.isEmpty, completer.results.isEmpty {
            Section("Adressen (VRR)") {
                ForEach(addresses) { resultButton($0) }
            }
        }
        if searching, vrrResults.isEmpty, completer.results.isEmpty {
            Section { HStack { Spacer(); ProgressView(); Spacer() } }
        } else if !searching, vrrResults.isEmpty, completer.results.isEmpty, savedMatches.isEmpty {
            Section {
                ContentUnavailableView.search(text: query)
            }
        }
    }

    private func resultButton(_ place: Place) -> some View {
        Button { pick(place) } label: {
            PlaceRow(place: place, label: nil)
        }
        .swipeActions(edge: .leading) {
            Button("Favorit", systemImage: "star.fill") { placeToSave = place }
                .tint(.yellow)
        }
        .contextMenu {
            Button("Als Favorit speichern", systemImage: "star") { placeToSave = place }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        completer.update(text, near: model.location.point)
        guard text.count >= 2 else {
            vrrResults = []
            return
        }
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        if let results = try? await model.client.searchPlaces(text, limit: 14), !Task.isCancelled {
            vrrResults = results
        }
    }

    private func pickCompletion(_ completion: MKLocalSearchCompletion) async {
        resolving = completion.title + completion.subtitle
        defer { resolving = nil }
        if let place = await AppleSearchCompleter.resolve(completion) {
            pick(place)
        } else {
            model.showToast("Ort konnte nicht gefunden werden", symbol: "mappin.slash")
        }
    }

    private func pick(_ place: Place) {
        onPick(place)
        dismiss()
    }
}

struct PlaceRow: View {
    let place: Place
    let label: String?
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol ?? place.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(tint.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(label ?? place.name)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let detail = label != nil ? place.name : place.subtitle {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var tint: Color {
        if symbol != nil { return .yellow.opacity(0.9) }
        switch place.kind {
        case .currentLocation: return .blue
        case .stop: return Palette.accent
        case .address: return .gray
        case .poi: return .red
        }
    }
}

/// Ort als Favorit speichern (Zuhause, Arbeit …).
struct SavePlaceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let place: Place
    @State private var label = ""
    @State private var symbol = "star.fill"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, z. B. Zuhause", text: $label)
                        .font(.title3.weight(.semibold))
                } footer: {
                    Text(place.name + (place.subtitle.map { ", \($0)" } ?? ""))
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 14) {
                        ForEach(SavedPlace.suggestedSymbols, id: \.self) { item in
                            Button {
                                symbol = item
                                if label.isEmpty { label = Self.defaultLabel(item) }
                            } label: {
                                Image(systemName: item)
                                    .font(.title3)
                                    .frame(width: 48, height: 48)
                                    .background(Circle().fill(symbol == item ? Palette.accent : Color.white.opacity(0.08)))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle("Favorit speichern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        model.savePlace(place, label: label.isEmpty ? place.name : label, symbol: symbol)
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let existing = model.savedPlaces.first(where: { $0.place.id == place.id }) {
                    label = existing.label
                    symbol = existing.symbol
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    static func defaultLabel(_ symbol: String) -> String {
        switch symbol {
        case "house.fill": "Zuhause"
        case "briefcase.fill": "Arbeit"
        case "graduationcap.fill": "Uni"
        case "heart.fill": "Familie"
        case "cart.fill": "Einkaufen"
        case "dumbbell.fill": "Sport"
        default: ""
        }
    }
}
