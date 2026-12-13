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

/// Liest und schreibt die Laden-Listen in Erinnerungen (eine Liste je Laden).
final class ReminderStore {
    static let shared = ReminderStore()

    /// Die Laden-Listen in der Reihenfolge der Knöpfe oben in der App.
    /// Die Namen müssen genau so in Erinnerungen stehen.
    static let shopNames = ["Globus", "Rewe", "Dienst", "Drogerie"]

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

    /// Die Laden-Listen, die es in Erinnerungen tatsächlich gibt, in fester Reihenfolge.
    func availableShops() -> [String] {
        let titles = Set(eventStore.calendars(for: .reminder).map(\.title))
        return Self.shopNames.filter { titles.contains($0) }
    }

    func list(named name: String) -> EKCalendar? {
        eventStore.calendars(for: .reminder).first { $0.title == name }
    }

    func openItems(in name: String) async -> [ShoppingItem] {
        guard let list = list(named: name) else { return [] }
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: [list])
        return await fetch(predicate)
    }

    func completedItems(in name: String, since date: Date) async -> [ShoppingItem] {
        guard let list = list(named: name) else { return [] }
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
