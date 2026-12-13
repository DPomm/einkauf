import ActivityKit
import Foundation

/// Startet, aktualisiert und beendet die Live-Aktivität auf dem Sperrbildschirm.
enum LiveActivityManager {
    /// Mehr passt im neuen Design nicht sicher auf den Sperrbildschirm (Höhe max. 160 pt).
    static let maxShownItems = 3

    private static var running: [Activity<EinkaufAttributes>] {
        Activity<EinkaufAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
    }

    static var isRunning: Bool {
        !running.isEmpty
    }

    static var areEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    static func state(open: [ShoppingItem], doneCount: Int) -> EinkaufAttributes.ContentState {
        let shown = open.prefix(maxShownItems).map {
            EinkaufAttributes.Item(id: $0.id, title: $0.title, category: $0.category.name,
                                   quantity: $0.quantity)
        }
        return EinkaufAttributes.ContentState(
            openItems: Array(shown), openCount: open.count, doneCount: doneCount)
    }

    static func start(shop: String, open: [ShoppingItem], doneCount: Int) async throws {
        await end()
        let content = ActivityContent(state: state(open: open, doneCount: doneCount), staleDate: nil)
        _ = try Activity<EinkaufAttributes>.request(
            attributes: EinkaufAttributes(listName: shop),
            content: content,
            pushType: nil)
    }

    static func update(open: [ShoppingItem], doneCount: Int) async {
        let content = ActivityContent(state: state(open: open, doneCount: doneCount), staleDate: nil)
        for activity in running {
            if open.isEmpty {
                // Alles erledigt: noch kurz anzeigen, dann verschwinden.
                await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(120)))
            } else {
                await activity.update(content)
            }
        }
    }

    static func end() async {
        for activity in Activity<EinkaufAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
