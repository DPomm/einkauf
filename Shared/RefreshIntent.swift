import AppIntents
import Foundation

/// Knopf „Aktualisieren“ in der Live-Aktivität: holt neue Artikel aus Erinnerungen,
/// z. B. wenn jemand während des Einkaufs etwas zur Liste hinzugefügt hat.
struct RefreshIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Einkaufsliste aktualisieren"
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await ShoppingController.shared.reload()
        #endif
        return .result()
    }
}
