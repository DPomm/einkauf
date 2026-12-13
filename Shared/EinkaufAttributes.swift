import ActivityKit
import Foundation

/// Daten der Live-Aktivität. Wird von App und Widget-Erweiterung gemeinsam genutzt.
struct EinkaufAttributes: ActivityAttributes {
    struct Item: Codable, Hashable, Identifiable {
        var id: String
        var title: String
        var category: String
        var quantity: Int?
    }

    struct ContentState: Codable, Hashable {
        /// Die nächsten offenen Artikel in Laden-Reihenfolge (höchstens 3).
        var openItems: [Item]
        var openCount: Int
        var doneCount: Int
    }

    /// Name des Ladens bzw. der Erinnerungen-Liste, z. B. „Globus“.
    var listName: String
}
