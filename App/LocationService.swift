import CoreLocation
import Foundation
import Observation

enum LocationServiceError: LocalizedError {
    case denied
    case restricted
    case unavailable
    case requestInProgress

    var errorDescription: String? {
        switch self {
        case .denied: "Der Standortzugriff ist ausgeschaltet. Du kannst ihn in den iOS-Einstellungen für Abfahrt erlauben."
        case .restricted: "Der Standortzugriff ist auf diesem Gerät eingeschränkt."
        case .unavailable: "Dein Standort konnte gerade nicht bestimmt werden."
        case .requestInProgress: "Die Standortbestimmung läuft bereits."
        }
    }
}

@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?

    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var lastLocation: CLLocation?
    private(set) var isLocating = false
    private(set) var lastError: String?

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 50
    }

    func locate() async throws -> CLLocation {
        if let lastLocation, abs(lastLocation.timestamp.timeIntervalSinceNow) < 120 {
            return lastLocation
        }
        guard continuation == nil else { throw LocationServiceError.requestInProgress }
        isLocating = true
        lastError = nil

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse:
                manager.requestLocation()
            case .denied:
                finish(.failure(LocationServiceError.denied))
            case .restricted:
                finish(.failure(LocationServiceError.restricted))
            @unknown default:
                finish(.failure(LocationServiceError.unavailable))
            }
        }
    }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    func invalidateCache() {
        lastLocation = nil
        lastError = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if continuation != nil { manager.requestLocation() }
        case .denied:
            if continuation != nil { finish(.failure(LocationServiceError.denied)) }
        case .restricted:
            if continuation != nil { finish(.failure(LocationServiceError.restricted)) }
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations
            .filter({ $0.horizontalAccuracy >= 0 })
            .min(by: { $0.horizontalAccuracy < $1.horizontalAccuracy }) else {
            finish(.failure(LocationServiceError.unavailable))
            return
        }
        lastLocation = location
        finish(.success(location))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        lastError = error.localizedDescription
        finish(.failure(error))
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        isLocating = false
        switch result {
        case .success(let location): continuation.resume(returning: location)
        case .failure(let error):
            lastError = error.localizedDescription
            continuation.resume(throwing: error)
        }
    }
}
