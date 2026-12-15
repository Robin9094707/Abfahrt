import SwiftUI

/// Verkehrsmittel und Routenoptionen.
struct TripOptionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var options = TripOptions()
    var onDone: (() -> Void)? = nil

    private struct Group: Identifiable {
        let title: String
        let categories: [ModeCategory]
        var id: String { title }
    }

    private let groups: [Group] = [
        Group(title: "Züge", categories: [.ice, .intercity, .regional, .sBahn]),
        Group(title: "Stadt", categories: [.uBahn, .tram, .bus, .expressBus]),
        Group(title: "Sonstiges", categories: [.onDemand, .ferry])
    ]

    var body: some View {
        NavigationStack {
            Form {
                ForEach(groups) { group in
                    Section(group.title) {
                        ForEach(group.categories) { category in
                            Toggle(isOn: binding(for: category)) {
                                Label {
                                    Text(category.title)
                                } icon: {
                                    Image(systemName: category.symbol)
                                        .foregroundStyle(options.excluded.contains(category) ? Color.secondary : tint(category))
                                }
                            }
                            .tint(tint(category))
                        }
                    }
                }

                Section {
                    Picker("Route", selection: $options.routeType) {
                        ForEach(TripOptions.RouteType.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Umstiege", selection: $options.maxChanges) {
                        Text("Beliebig").tag(Int?.none)
                        Text("Direkt").tag(Int?.some(0))
                        Text("Max. 1").tag(Int?.some(1))
                        Text("Max. 2").tag(Int?.some(2))
                        Text("Max. 3").tag(Int?.some(3))
                    }
                } header: {
                    Text("Route")
                }

                Section {
                    Picker("Gehtempo", selection: $options.walkSpeed) {
                        ForEach(TripOptions.WalkSpeed.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Stepper("Max. Fußweg: \(options.maxWalkMinutes) Min", value: $options.maxWalkMinutes, in: 5...40, step: 5)
                } header: {
                    Text("Zu Fuß")
                } footer: {
                    Text("ICE und IC lassen sich getrennt ausschalten. Die Optionen gelten auch für Alternativen während der Navigation.")
                }

                if !options.isDefault {
                    Section {
                        Button("Zurücksetzen", role: .destructive) { options = TripOptions() }
                    }
                }
            }
            .navigationTitle("Optionen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        model.setTripOptions(options)
                        onDone?()
                        dismiss()
                    }
                }
            }
            .onAppear { options = model.tripOptions }
        }
        .preferredColorScheme(.dark)
    }

    private func binding(for category: ModeCategory) -> Binding<Bool> {
        Binding(
            get: { !options.excluded.contains(category) },
            set: { enabled in
                if enabled { options.excluded.remove(category) } else { options.excluded.insert(category) }
            }
        )
    }

    private func tint(_ category: ModeCategory) -> Color {
        switch category {
        case .ice, .intercity: TransitMode.longDistance.tint
        case .regional: TransitMode.regionalTrain.tint
        case .sBahn: TransitMode.sBahn.tint
        case .uBahn: TransitMode.uBahn.tint
        case .tram: TransitMode.tram.tint
        case .bus, .expressBus: TransitMode.bus.tint
        case .onDemand: TransitMode.onDemand.tint
        case .ferry: TransitMode.ferry.tint
        }
    }
}
