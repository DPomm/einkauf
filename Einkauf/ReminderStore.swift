import EventKit
import Foundation

struct ShoppingItem: Identifiable, Hashable {
    let id: String
    /// Artikel ohne Menge, z. B. „Erbsen“.
    let title: String
    /// Menge aus dem Titel, z. B. 10 bei „10 × Erbsen“ oder „10 Erbsen“.
    let quantity: Int?
    let category: Category
    let done: Bool

    init(reminder: EKReminder) {
        id = reminder.calendarItemIdentifier
        let parsed = ItemText.parse(reminder.title ?? "")
        title = parsed.name
        quantity = parsed.quantity
        category = Category.of(parsed.name)
        done = reminder.isCompleted
    }
}

/// Liest und schreibt Mengen im Titel einer Erinnerung: „10 × Erbsen“.
enum ItemText {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(\d{1,5})\s*(?:[×*]\s*|[xX]\s+|\s+)(\S.*)$"#)

    static func parse(_ text: String) -> (name: String, quantity: Int?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = pattern.firstMatch(in: trimmed, range: range),
              let numberRange = Range(match.range(at: 1), in: trimmed),
              let nameRange = Range(match.range(at: 2), in: trimmed),
              let number = Int(trimmed[numberRange]), number > 0 else {
            return (trimmed, nil)
        }
        return (String(trimmed[nameRange]).trimmingCharacters(in: .whitespaces), number)
    }

    static func title(name: String, quantity: Int?) -> String {
        guard let quantity, quantity > 0 else { return name }
        return "\(quantity) × \(name)"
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

    /// Legt einen neuen Artikel in der Liste des Ladens an.
    @discardableResult
    func add(name: String, quantity: Int?, to shop: String) -> Bool {
        guard let list = list(named: shop) else { return false }
        let reminder = EKReminder(eventStore: eventStore)
        reminder.calendar = list
        reminder.title = ItemText.title(name: name, quantity: quantity)
        do {
            try eventStore.save(reminder, commit: true)
            return true
        } catch {
            print("Anlegen fehlgeschlagen: \(error)")
            return false
        }
    }

    /// Seit Build 21: wie `add`, gibt aber die Kennung der neuen Erinnerung zurück (für „Rückgängig“).
    func addReturningID(name: String, quantity: Int?, to shop: String) -> String? {
        guard let list = list(named: shop) else { return nil }
        let reminder = EKReminder(eventStore: eventStore)
        reminder.calendar = list
        reminder.title = ItemText.title(name: name, quantity: quantity)
        do {
            try eventStore.save(reminder, commit: true)
            return reminder.calendarItemIdentifier
        } catch {
            print("Anlegen fehlgeschlagen: \(error)")
            return nil
        }
    }

    /// Seit Build 21: löscht eine Erinnerung (nur für „Rückgängig“ nach dem Eintragen aus Todoist).
    @discardableResult
    func remove(id: String) -> Bool {
        guard let reminder = eventStore.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        do {
            try eventStore.remove(reminder, commit: true)
            return true
        } catch {
            print("Löschen fehlgeschlagen: \(error)")
            return false
        }
    }

    /// Seit Build 21: Vergleichsschlüssel eines Artikels – ohne Menge, ohne Klammer-Zusatz am Ende,
    /// Groß/Klein egal. „2 × Schinken (für 8 Personen)“ und „schinken“ sind derselbe Artikel.
    static func matchKey(_ name: String) -> String {
        var text = ItemText.parse(name).name
        if text.hasSuffix(")"), let open = text.lastIndex(of: "("), open > text.startIndex {
            text = String(text[..<open])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .lowercased()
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
