import EventKit
import Foundation

struct ShoppingItem: Identifiable, Hashable {
    let id: String
    let title: String
    let category: Category
    let done: Bool

    init(reminder: EKReminder) {
        id = reminder.calendarItemIdentifier
        title = reminder.title ?? ""
        category = Category.of(reminder.title ?? "")
        done = reminder.isCompleted
    }
}

/// Liest und schreibt die Erinnerungen-Liste „Einkäufe“.
final class ReminderStore {
    static let shared = ReminderStore()
    static let listName = "Einkäufe"

    let eventStore = EKEventStore()

    var isAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func requestAccess() async -> Bool {
        do {
            return try await eventStore.requestFullAccessToReminders()
        } catch {
            return false
        }
    }

    func shoppingList() -> EKCalendar? {
        eventStore.calendars(for: .reminder).first { $0.title == Self.listName }
    }

    func openItems() async -> [ShoppingItem] {
        guard let list = shoppingList() else { return [] }
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: [list])
        return await fetch(predicate)
    }

    func completedItems(since date: Date) async -> [ShoppingItem] {
        guard let list = shoppingList() else { return [] }
        let predicate = eventStore.predicateForCompletedReminders(
            withCompletionDateStarting: date, ending: nil, calendars: [list])
        return await fetch(predicate)
    }

    func setDone(_ done: Bool, id: String) {
        guard let reminder = eventStore.calendarItem(withIdentifier: id) as? EKReminder else { return }
        reminder.isCompleted = done
        do {
            try eventStore.save(reminder, commit: true)
        } catch {
            print("Speichern fehlgeschlagen: \(error)")
        }
    }

    private func fetch(_ predicate: NSPredicate) async -> [ShoppingItem] {
        await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { reminders in
                let items = (reminders ?? []).map(ShoppingItem.init(reminder:))
                continuation.resume(returning: items)
            }
        }
    }
}
