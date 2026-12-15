import CoreLocation
import Foundation
import Observation

/// Laufende Standortbestimmung, solange die App sichtbar ist.
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    private(set) var status: CLAuthorizationStatus
    private(set) var current: CLLocation?
    private(set) var isRunning = false

    var onUpdate: ((CLLocation) -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 8
        manager.activityType = .otherNavigation
    }

    var isAuthorized: Bool {
        status == .authorizedWhenInUse || status == .authorizedAlways
    }

    var isDenied: Bool {
        status == .denied || status == .restricted
    }

    var point: GeoPoint? {
        current.map { GeoPoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
    }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            guard !isRunning else { return }
            isRunning = true
            manager.startUpdatingLocation()
        default:
            break
        }
    }

    func stop() {
        isRunning = false
        manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        onAuthorizationChange?(status)
        if isAuthorized { start() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last(where: { $0.horizontalAccuracy >= 0 }) else { return }
        // Grobe Ausreißer ignorieren, wenn bereits ein guter Fix existiert.
        if let current, current.horizontalAccuracy < 30, location.horizontalAccuracy > 150,
           abs(current.timestamp.timeIntervalSince(location.timestamp)) < 30 {
            return
        }
        current = location
        onUpdate?(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DebugLogger.shared.log("Location error: \(error.localizedDescription)")
    }
}
