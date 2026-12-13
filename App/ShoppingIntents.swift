import AppIntents
import Foundation

/// „Einkauf starten“ – auch für Kurzbefehle und Automationen
/// (z. B. „Bei Ankunft am Globus“). Als LiveActivityIntent darf es die
/// Live-Aktivität auch starten, wenn die App gar nicht offen ist.
struct StartShoppingIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Einkauf starten"
    static var description = IntentDescription(
        "Zeigt die Liste des gewählten Ladens als Live-Aktivität auf dem Sperrbildschirm.")

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let problem = await ShoppingController.shared.startShopping()
        return .result(dialog: IntentDialog(stringLiteral: problem ?? "Einkauf gestartet."))
    }
}

struct StopShoppingIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Einkauf beenden"
    static var description = IntentDescription("Beendet die Live-Aktivität.")

    init() {}

    func perform() async throws -> some IntentResult {
        await ShoppingController.shared.stopShopping()
        return .result()
    }
}

/// Macht die Aktionen in der Kurzbefehle-App und für Siri sichtbar.
struct EinkaufShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartShoppingIntent(),
            phrases: ["Einkauf starten mit \(.applicationName)",
                      "Starte den Einkauf in \(.applicationName)"],
            shortTitle: "Einkauf starten",
            systemImageName: "cart.fill")
        AppShortcut(
            intent: StopShoppingIntent(),
            phrases: ["Einkauf beenden mit \(.applicationName)"],
            shortTitle: "Einkauf beenden",
            systemImageName: "stop.circle")
    }
}
