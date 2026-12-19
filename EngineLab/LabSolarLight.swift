import Foundation
import CoreLocation
import SwiftUI

/// Solar elevation using the NOAA fractional-year approximation. All times are UTC.
enum LabSolarLight {
    static func elevation(at date: Date, latitude: Double, longitude: Double) -> Double {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = utc.ordinality(of: .day, in: .year, for: date) ?? 1
        let minute = Double(utc.component(.hour, from: date) * 60 + utc.component(.minute, from: date))
        let yearLength = utc.range(of: .day, in: .year, for: date)?.count ?? 365
        let g = 2 * Double.pi / Double(yearLength) * (Double(day - 1) + minute / 1440 - 0.5)
        let shift = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2*g) - 0.040849 * sin(2*g))
        let declination = 0.006918 - 0.399912*cos(g) + 0.070257*sin(g) - 0.006758*cos(2*g) + 0.000907*sin(2*g) - 0.002697*cos(3*g) + 0.00148*sin(3*g)
        let radians = Double.pi / 180
        let angle = ((minute + shift + 4 * longitude) / 4 - 180) * radians
        let lat = latitude * radians
        let sine = sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(angle)
        return asin(max(-1, min(1, sine))) / radians
    }
}

@MainActor final class LabSolarLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var point: CLLocationCoordinate2D?
    private let manager = CLLocationManager()
    private var active = false

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.delegate = self
    }

    func setActive(_ enabled: Bool) {
        active = enabled
        guard enabled else { manager.stopUpdatingLocation(); point = nil; return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: point = nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if active { setActive(true) } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        Task { @MainActor in if active { point = coordinate } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in point = nil }
    }
}
