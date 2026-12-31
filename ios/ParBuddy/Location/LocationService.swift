import CoreLocation
import Foundation

@MainActor
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var sample: GPSSample?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()
    private var simulatedCoordinate: LatLon?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
        manager.activityType = .fitness
        authorization = manager.authorizationStatus
        loadSimulatedLocationIfConfigured()
    }

    private func loadSimulatedLocationIfConfigured() {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-UITestSimulatedLocation"), idx + 1 < args.count {
            let parts = args[idx + 1].split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, let lat = parts[0], let lon = parts[1] {
                simulatedCoordinate = LatLon(lat: lat, lon: lon)
                authorization = .authorizedWhenInUse
                sample = GPSSample(
                    coordinate: LatLon(lat: lat, lon: lon),
                    horizontalAccuracyMeters: 4.0,
                    timestamp: Date(),
                    altitudeMeters: 15,
                    verticalAccuracyMeters: 3
                )
            }
        }
    }

    func start() {
        if let sim = simulatedCoordinate {
            sample = GPSSample(
                coordinate: sim,
                horizontalAccuracyMeters: 4.0,
                timestamp: Date(),
                altitudeMeters: 15,
                verticalAccuracyMeters: 3
            )
            return
        }
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func stop() {
        if simulatedCoordinate != nil { return }
        manager.stopUpdatingLocation()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.simulatedCoordinate == nil else { return }
            let status = manager.authorizationStatus
            self.authorization = status
            PairingDiagnostics.shared.log("Location authorization changed: \(Self.authLabel(status))")
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                manager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let sample = GPSSample(
            coordinate: LatLon(lat: location.coordinate.latitude, lon: location.coordinate.longitude),
            horizontalAccuracyMeters: location.horizontalAccuracy,
            timestamp: location.timestamp,
            altitudeMeters: location.verticalAccuracy >= 0 ? location.altitude : nil,
            verticalAccuracyMeters: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil
        )
        Task { @MainActor in
            guard self.simulatedCoordinate == nil else { return }
            self.sample = sample
        }
    }

    private static func authLabel(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorizedAlways: return "authorizedAlways"
        case .authorizedWhenInUse: return "authorizedWhenInUse"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }
}
