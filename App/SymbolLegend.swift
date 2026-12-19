import SwiftUI

struct SymbolLegend: View {
    var body: some View {
        List {
            Section("Auf der Abfahrtstafel") {
                ForEach(TransitMode.allCases, id: \.self) { mode in
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mode.title).font(.headline)
                            Text(description(mode)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: mode.symbol)
                            .foregroundStyle(mode.tint)
                            .frame(width: 32)
                    }
                    .padding(.vertical, 3)
                }
            }
            Section("In der Routenplanung") {
                ForEach(ModeCategory.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol)
                }
                Label("Fußweg", systemImage: "figure.walk")
            }
            Section("Positionsangaben") {
                Label("iPhone-GPS zeigt nach dem Einsteigen deinen Standort auf dem Fahrweg.", systemImage: "location.fill")
                Label("Die Fahrzeugposition zwischen zwei Halten wird aus den verfügbaren Zeiten geschätzt.", systemImage: "clock")
                Label("Echtzeit bedeutet, dass der VRR die Fahrt überwacht oder eine Zeitprognose liefert. Daraus folgt keine GPS-Ortung des Fahrzeugs.", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        .navigationTitle("Symbollegende")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func description(_ mode: TransitMode) -> String {
        switch mode {
        case .longDistance: "ICE, IC oder EC. Prüfe, ob dein Ticket gilt."
        case .regionalTrain: "Regionalexpress (RE) oder Regionalbahn (RB)."
        case .sBahn: "S-Bahn im Stadt- und Regionalverkehr."
        case .uBahn: "U-Bahn oder Stadtbahn, etwa die U79."
        case .tram: "Straßenbahn, zum Beispiel die Duisburger 901."
        case .bus: "Linienbus, auch Schnell- und Nachtbusse."
        case .replacementBus: "Ersatzverkehr. Die Ersatzhaltestelle kann woanders liegen."
        case .onDemand: "Das Auto steht für eine Bedarfsfahrt, etwa ein Anruf-Sammel-Taxi. Eine Anmeldung kann nötig sein."
        case .ferry: "Verbindung übers Wasser."
        case .other: "Das Verkehrsmittel ist nicht eindeutig angegeben."
        }
    }
}
