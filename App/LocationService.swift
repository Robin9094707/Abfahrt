import CoreLocation
import Foundation
import Observation

/// Standortbestimmung. Im Vordergrund immer, im Hintergrund nur während einer Fahrt
/// oder solange ein standortbasierter Wecker aktiv ist.
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    enum Precision: Equatable {
        /// Steig-Erkennung, Fahrt-Tracking.
        case navigation
        /// Navigation: jede Sekunde ein Punkt, auch im Stillstand.
        case turnByTurn
        /// Losgeh- und Haltestellen-Wecker aus der Ferne.
        case coarse
    }

    private let manager = CLLocationManager()
    private var backgroundSession: CLBackgroundActivitySession?

    private(set) var status: CLAuthorizationStatus
    private(set) var platformSamples: [PlatformLocator.Sample] = []
    private(set) var current: CLLocation?
    private(set) var isRunning = false
    private(set) var isInBackgroundMode = false
    private var precision: Precision = .navigation

    var onUpdate: ((CLLocation) -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        apply(.navigation)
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

    /// Aktueller, frischer Standort (höchstens `maxAge` Sekunden alt).
    func freshPoint(maxAge: TimeInterval = 300) -> GeoPoint? {
        guard let current, Date().timeIntervalSince(current.timestamp) < maxAge else { return nil }
        return point
    }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    /// Fragt (einmalig) nach „Immer“, damit Standort-Wecker auch im Hintergrund zuverlässig sind.
    func requestAlwaysPermission() {
        guard manager.authorizationStatus == .authorizedWhenInUse else { return }
        manager.requestAlwaysAuthorization()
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
        guard !isInBackgroundMode else { return }
        isRunning = false
        manager.stopUpdatingLocation()
    }

    func setPrecision(_ value: Precision) {
        guard value != precision else { return }
        apply(value)
    }

    private func apply(_ value: Precision) {
        precision = value
        switch value {
        case .navigation:
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.distanceFilter = kCLDistanceFilterNone
        case .turnByTurn:
            manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
            manager.distanceFilter = kCLDistanceFilterNone
        case .coarse:
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.distanceFilter = 60
        }
    }

    /// Hält die Standortbestimmung auch im Hintergrund am Laufen (blauer Hinweis in der Statusleiste).
    func setBackgroundTracking(_ enabled: Bool) {
        guard enabled != isInBackgroundMode, isAuthorized || !enabled else { return }
        isInBackgroundMode = enabled
        if enabled {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            backgroundSession = CLBackgroundActivitySession()
            if !isRunning {
                isRunning = true
                manager.startUpdatingLocation()
            }
        } else {
            backgroundSession?.invalidate()
            backgroundSession = nil
            manager.allowsBackgroundLocationUpdates = false
            manager.showsBackgroundLocationIndicator = false
        }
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
        guard location.timestamp >= (current?.timestamp ?? .distantPast) else { return }
        let sample = PlatformLocator.Sample(point: GeoPoint(latitude: location.coordinate.latitude,
                                                           longitude: location.coordinate.longitude),
                                            accuracy: location.horizontalAccuracy, date: location.timestamp)
        platformSamples = Array((platformSamples + [sample]).suffix(6))
        current = location
        onUpdate?(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DebugLogger.shared.log("Location error: \(error.localizedDescription)")
    }
}
