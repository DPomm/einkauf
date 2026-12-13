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

    func stopShopping() async {
        await LiveActivityManager.end()
        shopping = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
