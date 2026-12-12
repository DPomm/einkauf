import Foundation
import SwiftUI
import UIKit

@MainActor
final class ShoppingController: ObservableObject {
    static let shared = ShoppingController()

    @Published private(set) var open: [ShoppingItem] = []
    @Published private(set) var done: [ShoppingItem] = []
    @Published private(set) var authorized = false
    @Published private(set) var listFound = true
    @Published private(set) var shopping = false
    @Published var errorMessage: String?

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

    func reload() async {
        guard store.isAuthorized else { return }
        authorized = true
        listFound = store.shoppingList() != nil
        let openItems = await store.openItems()
        open = openItems.sorted { lhs, rhs in
            lhs.category != rhs.category
                ? lhs.category < rhs.category
                : lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        done = await store.completedItems(since: sessionStart)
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

    /// Startet die Live-Aktivität. Gibt bei einem Problem einen Hinweistext zurück.
    @discardableResult
    func startShopping() async -> String? {
        sessionStart = Date()
        await reload()
        var problem: String?
        if open.isEmpty {
            problem = "Die Liste „\(ReminderStore.listName)“ ist leer."
        } else if !LiveActivityManager.areEnabled {
            problem = "Live-Aktivitäten sind aus. Einstellungen → Einkauf → Live-Aktivitäten einschalten."
        } else {
            do {
                try await LiveActivityManager.start(open: open, doneCount: 0)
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
