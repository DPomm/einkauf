import AppIntents
import Foundation

/// Wird vom Abhak-Knopf in der Live-Aktivität ausgelöst.
/// iOS führt `perform()` bei einem LiveActivityIntent im Prozess der App aus,
/// deshalb steckt die eigentliche Arbeit nur im App-Ziel.
struct ToggleItemIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Artikel abhaken"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Artikel-ID")
    var itemID: String

    init() {}

    init(itemID: String) {
        self.itemID = itemID
    }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await ShoppingController.shared.checkOff(id: itemID)
        #endif
        return .result()
    }
}
