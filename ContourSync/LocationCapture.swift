import Foundation
import CoreLocation
import Combine
import ContourCore

final class LocationCapture: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var approximateArea: String?
    @Published var capturedAt: Date?
    @Published var status = "Location is optional"
    @Published var working = false
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var requested = false
    override init() {
        super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }
    func capture() {
        guard !working else { return }
        requested = true; working = true; status = "Finding a nearby area…"
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: requested = false; working = false; status = "Location access is off. You can enable it in iOS Settings."
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard requested else { return }
        if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse { manager.requestLocation() }
        else if manager.authorizationStatus != .notDetermined { requested = false; working = false; status = "Location permission was not granted" }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        requested = false
        guard let value = locations.last, value.horizontalAccuracy >= 0, abs(value.timestamp.timeIntervalSinceNow) < 120 else {
            working = false; status = "No recent location available. Try again."; return
        }
        geocoder.reverseGeocodeLocation(value) { [weak self] placemarks, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.working = false
                guard let place = placemarks?.first else { self.status = error?.localizedDescription ?? "No nearby area name found. Try again."; return }
                let area = ApproximateArea.label(neighborhood: place.subLocality, city: place.locality, region: place.administrativeArea, postalCode: place.postalCode, country: place.country)
                guard !area.isEmpty else { self.status = "No nearby area name found"; return }
                self.capturedAt = value.timestamp; self.approximateArea = area
                self.status = "Approximate location found"
            }
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        requested = false; working = false; status = error.localizedDescription
    }
}
