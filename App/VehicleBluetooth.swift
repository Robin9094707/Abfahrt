import Combine
import Foundation
import CoreBluetooth
import SwiftUI

/// Heuristik für lesbare Funknamen. Keine Auswertung privater Beacon-Kennungen.
struct VehicleSignals {
    private struct Observation {
        let start: Date
        var last: Date
        var samples: Int
    }
    private var signals: [String: Observation] = [:]

    static func candidate(_ raw: String) -> String? {
        guard raw.count <= 40 else { return nil }
        let name = raw.uppercased().components(separatedBy: CharacterSet(charactersIn: "-_ "))
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard name.range(of: #"^(DVG|RHEINBAHN|RUHRBAHN|BOGESTRA|DSW21|NIAG|SWK|WSW|DB) (BUS|WAGEN|FAHRZEUG|TRAM|ZUG|TW|WGN) [0-9]{2,6}$"#,
                         options: .regularExpression) != nil else { return nil }
        return name
    }

    mutating func record(_ name: String, rssi: Int, at date: Date) {
        guard (-76 ... -1).contains(rssi), let key = Self.candidate(name) else { return }
        var signal = signals[key] ?? Observation(start: date, last: date, samples: 0)
        if date.timeIntervalSince(signal.last) > 6 { signal = Observation(start: date, last: date, samples: 0) }
        signal.samples += 1
        signal.last = date
        signals[key] = signal
    }

    func results(at date: Date) -> [String] {
        signals.filter { _, signal in
            signal.samples >= 4 && signal.last.timeIntervalSince(signal.start) >= 6 &&
                date.timeIntervalSince(signal.last) <= 5
        }.keys.sorted()
    }
}

@MainActor
final class VehicleScanner: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    @Published private(set) var scanning = false
    @Published private(set) var status = "Nur für offen gesendete Fahrzeugnamen. Viele Fahrzeuge senden keinen lesbaren Namen."
    private var manager: CBCentralManager?
    private var readings = VehicleSignals()
    private var timeout: Task<Void, Never>?

    func start() {
        guard !scanning else { return }
        scanning = true
        status = "Bluetooth wird vorbereitet …"
        if let manager { centralManagerDidUpdateState(manager) }
        else { manager = CBCentralManager(delegate: self, queue: .main) }
    }

    func stop(_ message: String = "Suche beendet.") {
        timeout?.cancel()
        timeout = nil
        if manager?.isScanning == true { manager?.stopScan() }
        readings = VehicleSignals()
        scanning = false
        status = message
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard scanning else { return }
        switch central.state {
        case .poweredOn:
            guard !central.isScanning else { return }
            status = "Suche 20 Sekunden lang nach wiederholten Signalen …"
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard let self, self.scanning else { return }
                let nearby = self.readings.results(at: Date())
                if nearby.count == 1, let name = nearby.first {
                    self.stop("Funksignal in der Nähe · " + name + ". Bitte mit der Nummer am Fahrzeug vergleichen.")
                } else if nearby.isEmpty {
                    self.stop("Kein eindeutiger Fahrzeugname empfangen. Die GPS-Erkennung bleibt unverändert.")
                } else {
                    self.stop("Mehrere mögliche Fahrzeuge in der Nähe. Eine Zuordnung ist nicht möglich.")
                }
            }
        case .unauthorized: stop("Bluetooth-Zugriff ist in den iOS-Einstellungen gesperrt.")
        case .poweredOff: stop("Bluetooth ist ausgeschaltet.")
        case .unsupported: stop("Dieses Gerät unterstützt den Bluetooth-Scan nicht.")
        case .resetting: stop("Bluetooth startet neu. Probiere es gleich noch einmal.")
        case .unknown: break
        @unknown default: stop("Bluetooth ist gerade nicht verfügbar.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning, let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String else { return }
        readings.record(name, rssi: RSSI.intValue, at: Date())
    }
}

struct VehicleScanCard: View {
    @StateObject private var scanner = VehicleScanner()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Bluetooth · experimentell", systemImage: "antenna.radiowaves.left.and.right")
                .font(.headline)
            Text(scanner.status).font(.subheadline)
            Button {
                if scanner.scanning { scanner.stop() } else { scanner.start() }
            } label: {
                HStack {
                    if scanner.scanning { ProgressView().controlSize(.small) }
                    Text(scanner.scanning ? "Suche stoppen" : "Fahrzeugnamen suchen")
                }
            }.buttonStyle(.bordered)
            Text("Kein VRR-Fahrzeugnachweis. Ein Signal kann vom Nachbargleis kommen. Nur auf diesem iPhone, ohne Kopplung oder Speicherung. Die gewählte Fahrt bleibt unverändert.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardPadding().glassCard()
        .onDisappear { scanner.stop() }
        .onChange(of: phase) { _, value in
            if value == .background { scanner.stop() }
        }
    }
}
