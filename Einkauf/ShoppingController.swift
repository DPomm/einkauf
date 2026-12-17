import Foundation
import SwiftUI
import UIKit

@MainActor
final class ShoppingController: ObservableObject {
    static let shared = ShoppingController()

    @Published private(set) var open: [ShoppingItem] = []
    @Published private(set) var done: [ShoppingItem] = []
    @Published private(set) var authorized = false
    /// Laden-Listen, die es in Erinnerungen gibt.
    @Published private(set) var shops: [String] = []
    @Published private(set) var shopping = false
    @Published var errorMessage: String?

    /// Der gewählte Laden. Bleibt beim nächsten Öffnen erhalten.
    @Published private(set) var selectedShop: String =
        UserDefaults.standard.string(forKey: "selectedShop") ?? ReminderStore.shopNames[0]

    private let store = ReminderStore.shared
    private let sessionKey = "sessionStart"

    /// Beginn des aktuellen Einkaufs. Erledigte Artikel ab diesem Zeitpunkt
    /// werden unten in der Liste angezeigt und können zurückgeholt werden.
    private var sessionStart: Date {
        get {
            let stored = UserDefaults.standard.double(forKey: sessionKey)
            return stored > 0 ? Date(timeIntervalSince1970: stored)
                              : Date().addingTimeInterval(-6 * 3600)
        }
        set { UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: sessionKey) }
    }

    struct ItemGroup: Identifiable {
        let category: Category
        let items: [ShoppingItem]
        var id: Int { category.rawValue }
    }

    var listFound: Bool { shops.contains(selectedShop) }

    /// Offene Artikel nach Laden-Bereich gruppiert, Bereiche in Laden-Reihenfolge.
    var grouped: [ItemGroup] {
        let byCategory = Dictionary(grouping: open, by: { $0.category })
        return byCategory.keys.sorted().map { key in
            ItemGroup(category: key, items: byCategory[key] ?? [])
        }
    }

    func setup() async {
        if store.isAuthorized {
            authorized = true
        } else {
            authorized = await store.requestAccess()
        }
        await reload()
    }

    /// Wechselt den Laden. Während ein Einkauf läuft, bleibt der Laden fest.
    func select(_ shop: String) async {
        guard !shopping, shop != selectedShop else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        selectedShop = shop
        UserDefaults.standard.set(shop, forKey: "selectedShop")
        await reload()
    }

    func reload() async {
        guard store.isAuthorized else { return }
        authorized = true
        shops = store.availableShops()
        if !shops.contains(selectedShop), let first = shops.first, !shopping {
            selectedShop = first
            UserDefaults.standard.set(first, forKey: "selectedShop")
        }
        let openItems = await store.openItems(in: selectedShop)
        open = openItems.sorted { lhs, rhs in
            lhs.category != rhs.category
                ? lhs.category < rhs.category
                : lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        done = await store.completedItems(in: selectedShop, since: sessionStart)
        shopping = LiveActivityManager.isRunning
        await LiveActivityManager.update(open: open, doneCount: done.count)
        if open.isEmpty { shopping = false }
        UIApplication.shared.isIdleTimerDisabled = shopping
    }

    func toggle(_ item: ShoppingItem) async {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        store.setDone(!item.done, id: item.id)
        await reload()
    }

    /// Trägt Artikel in die Liste des gewählten Ladens ein.
    /// „Brot, 10 Erbsen“ ergibt zwei Einträge. Das Mengenfeld gilt nur,
    /// wenn genau ein Artikel ohne eigene Zahl eingegeben wurde.
    /// Gibt die Zahl der eingetragenen Artikel zurück.
    @discardableResult
    func add(text: String, quantityField: String) async -> Int {
        await add(text: text, quantityField: quantityField, to: selectedShop)
    }

    /// Trägt Artikel in die Liste eines bestimmten Ladens ein, ohne den gewählten Laden zu wechseln
    /// (seit Build 18 für den Plus-Knopf in der Tab-Leiste).
    @discardableResult
    func add(text: String, quantityField: String = "", to shop: String) async -> Int {
        let parts = text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let fieldQuantity = Int(quantityField.filter(\.isNumber))
        var added = 0
        for part in parts {
            var (name, quantity) = ItemText.parse(part)
            if parts.count == 1, quantity == nil { quantity = fieldQuantity }
            guard !name.isEmpty else { continue }
            if store.add(name: name, quantity: quantity, to: shop) { added += 1 }
        }
        if added > 0 {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else if !parts.isEmpty {
            errorMessage = "Eintragen in „\(shop)“ hat nicht geklappt."
        }
        await reload()
        return added
    }

    /// Ergebnis von `importItems` (seit Build 21).
    struct ImportOutcome {
        /// Kennungen der neu angelegten Erinnerungen, je Artikelname (für „Rückgängig“).
        var added: [(name: String, id: String)] = []
        /// Artikel, die schon offen auf der Liste standen (nicht doppelt eingetragen).
        var skipped: [String] = []
        /// Artikel, die nicht eingetragen werden konnten.
        var failed: [String] = []
        /// Grund, wenn gar nichts ging (keine Liste, kein Zugriff).
        var reason: String?
    }

    /// Seit Build 21: trägt fertig zerlegte Artikel in die Liste eines Ladens ein, ohne den gewählten
    /// Laden zu wechseln. Steht ein Artikel schon offen auf der Liste, wird er übersprungen.
    /// Der Einkauf kennt dabei weder Todoist noch das Cockpit.
    func importItems(_ items: [(name: String, quantity: Int?)], to shop: String) async -> ImportOutcome {
        var outcome = ImportOutcome()
        guard store.isAuthorized else {
            outcome.reason = "Kein Zugriff auf Erinnerungen"
            outcome.failed = items.map { $0.name }
            return outcome
        }
        guard store.list(named: shop) != nil else {
            outcome.reason = "In Erinnerungen fehlt die Liste „\(shop)“"
            outcome.failed = items.map { $0.name }
            return outcome
        }
        var present = Set(await store.openItems(in: shop).map { ReminderStore.matchKey($0.title) })
        for item in items {
            let key = ReminderStore.matchKey(item.name)
            if present.contains(key) {
                outcome.skipped.append(item.name)
                continue
            }
            if let id = store.addReturningID(name: item.name, quantity: item.quantity, to: shop) {
                outcome.added.append((name: item.name, id: id))
                present.insert(key)
            } else {
                outcome.failed.append(item.name)
            }
        }
        if !outcome.added.isEmpty { await reload() }
        return outcome
    }

    /// Seit Build 21: „Rückgängig“ nach dem Eintragen aus Todoist – entfernt genau diese Erinnerungen.
    func removeImported(ids: [String]) async {
        for id in ids { store.remove(id: id) }
        await reload()
    }

    /// Wird vom Knopf in der Live-Aktivität aufgerufen.
    func checkOff(id: String) async {
        store.setDone(true, id: id)
        await reload()
    }

    /// Startet die Live-Aktivität für den gewählten Laden. Gibt bei einem Problem einen Hinweistext zurück.
    @discardableResult
    func startShopping() async -> String? {
        sessionStart = Date()
        await reload()
        var problem: String?
        if !listFound {
            problem = "In Erinnerungen gibt es keine Liste „\(selectedShop)“."
        } else if open.isEmpty {
            problem = "Die Liste „\(selectedShop)“ ist leer."
        } else if !LiveActivityManager.areEnabled {
            problem = "Live-Aktivitäten sind aus. Einstellungen → Einkauf → Live-Aktivitäten einschalten."
        } else {
            do {
                try await LiveActivityManager.start(shop: selectedShop, open: open, doneCount: 0)
                shopping = true
                UIApplication.shared.isIdleTimerDisabled = true
            } catch {
                problem = "Live-Aktivität ließ sich nicht starten: \(error.localizedDescription)"
            }
        }
        errorMessage = problem
        return problem
    }

    /// Von der Mitteilung am Laden: Laden wählen und Einkauf sofort starten.
    func startShopping(at shop: String) async {
        if shopping, shop != selectedShop { await stopShopping() }
        if shop != selectedShop {
            selectedShop = shop
            UserDefaults.standard.set(shop, forKey: "selectedShop")
        }
        if !LiveActivityManager.isRunning {
            await startShopping()
        } else {
            await reload()
        }
    }

    func stopShopping() async {
        await LiveActivityManager.end()
        shopping = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
