import Foundation

/// Seit Build 20a: gemeinsamer Speicher von App und Widget über eine App-Gruppe.
/// Nur App und Widget nutzen diese Datei (nicht die Teilen-Erweiterung).
enum AppGroup {
    static let preferred = "group.de.einkaufsliste.einkauf"

    /// Die Gruppe, die dieser Prozess wirklich sieht (nil = keine Gruppe, also kein gemeinsamer Speicher).
    /// Der Signierer könnte die Kennung umschreiben, deshalb wird nicht nur `preferred` versucht,
    /// sondern auch, was im eingebetteten Profil steht.
    static let id: String? = resolve()

    /// Gruppen aus `embedded.mobileprovision` (leer, wenn es das Profil nicht gibt oder es sich nicht lesen lässt).
    static var profileGroups: [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)),
              start.lowerBound < end.upperBound else { return [] }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let object = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let dict = object as? [String: Any],
              let entitlements = dict["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return groups
    }

    private static func resolve() -> String? {
        var candidates = [preferred]
        for group in profileGroups where !candidates.contains(group) {
            candidates.append(group)
        }
        for candidate in candidates {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }
        return nil
    }
}

/// Der Stand, den die App für das Widget ablegt. In 20a nur eine Zahl und die Uhrzeit.
struct WidgetSnapshot: Codable, Equatable {
    var count: Int
    var stand: Date
}

enum WidgetStore {
    private static let key = "widget.snapshot.v1"

    private static var defaults: UserDefaults? {
        guard let id = AppGroup.id else { return nil }
        return UserDefaults(suiteName: id)
    }

    static func read() -> WidgetSnapshot? {
        guard let store = defaults, let data = store.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    @discardableResult
    static func write(_ snapshot: WidgetSnapshot) -> Bool {
        guard let store = defaults, let data = try? JSONEncoder().encode(snapshot) else { return false }
        store.set(data, forKey: key)
        return true
    }
}
