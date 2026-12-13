import CoreLocation
import Foundation

/// Die Filialen, bei denen die App eine Mitteilung schickt.
/// Neue Filiale: hier eintragen (Liste muss in ReminderStore.shopNames stehen).
struct StoreLocation {
    let id: String
    /// Name der Erinnerungen-Liste, z. B. „Globus“.
    let shop: String
    let label: String
    let latitude: Double
    let longitude: Double
    /// Umkreis in Metern.
    let radius: Double
    /// Wartezeit nach dem Ankommen, bevor die Mitteilung kommt (0 = sofort).
    let delay: TimeInterval

    var region: CLCircularRegion {
        let region = CLCircularRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            radius: radius, identifier: id)
        region.notifyOnEntry = true
        region.notifyOnExit = true
        return region
    }

    static let all: [StoreLocation] = [
        StoreLocation(id: "globus-isserstedt", shop: "Globus", label: "Globus Isserstedt",
                      latitude: 50.9578904, longitude: 11.509032, radius: 200, delay: 0),
        StoreLocation(id: "rewe-apolda-friedens", shop: "Rewe", label: "Rewe Straße des Friedens",
                      latitude: 51.0227019, longitude: 11.5113364, radius: 120, delay: 180),
        StoreLocation(id: "rewe-apolda-utenbacher", shop: "Rewe", label: "Rewe Utenbacher Straße",
                      latitude: 51.0233382, longitude: 11.5232544, radius: 120, delay: 180),
        StoreLocation(id: "rossmann-apolda", shop: "Drogerie", label: "Rossmann Apolda",
                      latitude: 51.0227279, longitude: 11.5107759, radius: 120, delay: 180),
        StoreLocation(id: "rossmann-suessenborn", shop: "Drogerie", label: "Rossmann Süßenborn",
                      latitude: 50.9829828, longitude: 11.3833758, radius: 120, delay: 180),
    ]

    static func with(id: String) -> StoreLocation? {
        all.first { $0.id == id }
    }
}
