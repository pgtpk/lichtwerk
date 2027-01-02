import CoreLocation
import Foundation
import Observation

/// Ort einer Aufnahme, wie ihn der Ortsstempel zeigt.
struct PlaceStamp: Codable, Hashable, Sendable {
    var name: String?
    var latitude: Double
    var longitude: Double

    /// „52.5200° N, 13.4050° O“
    var coordinateText: String {
        String(format: "%.4f° %@, %.4f° %@", abs(latitude), latitude >= 0 ? "N" : "S", abs(longitude), longitude >= 0 ? "O" : "W")
    }

    /// Text des Ortsstempels, mit oder ohne Koordinaten.
    func text(withCoordinates: Bool) -> String {
        guard let name, !name.isEmpty else { return coordinateText }
        return withCoordinates ? name + " · " + coordinateText : name
    }
}

/// Standort und Kompass für die Info-Icons. Läuft nur, solange mindestens ein Icon eingeschaltet
/// und die Kamera zu sehen ist; fragt die Berechtigung erst dann an.
/// Der Ortsname wird nur neu ermittelt, wenn sich der Standort merklich geändert hat.
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    enum Status: Equatable, Sendable {
        case idle
        case waiting
        case denied
        case active
    }

    private(set) var status: Status = .idle
    private(set) var latitude: Double?
    private(set) var longitude: Double?
    /// Blickrichtung des Geräts in Grad, im Uhrzeigersinn von Norden.
    private(set) var heading: Double?
    private(set) var placeName: String?

    private let manager = CLLocationManager()
    private var wanted = false
    private var running = false
    private var named: (latitude: Double, longitude: Double, at: Date)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 100
        manager.headingFilter = 3
    }

    var place: PlaceStamp? {
        guard let latitude, let longitude else { return nil }
        return PlaceStamp(name: placeName, latitude: latitude, longitude: longitude)
    }

    /// Schaltet die Ortung ein oder aus. Beim ersten Einschalten fragt iOS nach der Berechtigung.
    func setActive(_ active: Bool) {
        wanted = active
        apply()
    }

    private func apply() {
        guard wanted else {
            if running {
                manager.stopUpdatingLocation()
                manager.stopUpdatingHeading()
                running = false
            }
            if status != .denied { status = .idle }
            return
        }
        switch manager.authorizationStatus {
        case .notDetermined:
            status = .waiting
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            if !running {
                manager.startUpdatingLocation()
                if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
                running = true
            }
            status = latitude == nil ? .waiting : .active
        default:
            status = .denied
        }
    }

    private func update(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
        if wanted { status = .active }

        // Ortsnamen nur nach etwa einem halben Kilometer oder zehn Minuten neu ermitteln.
        if let named {
            let moved = CLLocation(latitude: named.latitude, longitude: named.longitude)
                .distance(from: CLLocation(latitude: latitude, longitude: longitude))
            if moved < 500, Date().timeIntervalSince(named.at) < 600 { return }
        }
        named = (latitude, longitude, Date())
        Task {
            let name = await Self.name(latitude: latitude, longitude: longitude)
            if let name { self.placeName = name }
        }
    }

    nonisolated private static func name(latitude: Double, longitude: Double) async -> String? {
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude))
        return placemarks?.first?.locality ?? placemarks?.first?.name
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.apply() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        let latitude = coordinate.latitude
        let longitude = coordinate.longitude
        Task { @MainActor in self.update(latitude: latitude, longitude: longitude) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let value = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        Task { @MainActor in self.heading = value }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Kein Standort verfügbar: Die Icons zeigen weiter den letzten bekannten Stand.
    }
}

/// Schlüssel der Einstellungen für Sucher und Info-Icons. Die Ansichten lesen sie über `@AppStorage`.
enum Pref {
    static let cleanViewfinder = "form35.clean"
    static let idleDelay = "form35.idleDelay"
    static let infoAlwaysVisible = "form35.info.always"
    static let showLocation = "form35.info.location"
    static let showGolden = "form35.info.golden"
    static let showBlue = "form35.info.blue"
    static let showSun = "form35.info.sun"
    static let showCoordinates = "form35.info.coordinates"
    static let stampOnExport = "form35.export.stamp"
    static let dim = "form35.dim"
    /// Ältere Originale nach dem Hochladen vom Gerät nehmen.
    static let cloudOffload = "form35.cloud.offload"
    /// So viele der jüngsten Originale bleiben immer auf dem Gerät.
    static let cloudKeepLocal = 40
    /// Das iPhone lässt sich von einem iPad im selben Netz als Kamera finden.
    static let liveAllowed = "form35.live.allowed"
    /// Horizontlinie im Livebild auf dem iPad.
    static let liveLevel = "form35.live.level"
    static let grid = "form35.finder.grid"
    static let peaking = "form35.finder.peaking"
    static let zebra = "form35.finder.zebra"

    static let delays: [Double] = [2, 3, 5, 10]

    /// Der aufgeräumte Sucher ist Standard; die Info-Icons sind aus, bis sie jemand einschaltet.
    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [cleanViewfinder: true, idleDelay: 3.0, dim: 0.45, cloudOffload: true, liveLevel: true])
    }

    static func anyInfoEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        [showLocation, showGolden, showBlue, showSun].contains { defaults.bool(forKey: $0) }
    }
}

/// Wann der aufgeräumte Sucher die Nebenanzeigen ausblendet.
struct IdlePolicy: Equatable, Sendable {
    var enabled: Bool
    var delay: TimeInterval

    /// `blocked` gilt, solange eine Einstellung offen ist oder eine Aufnahme läuft.
    func shouldHide(lastActivity: Date, now: Date, blocked: Bool) -> Bool {
        enabled && !blocked && now.timeIntervalSince(lastActivity) >= delay
    }
}
