import Foundation
import WidgetKit

/// Seit Build 20: schreibt den Stand für das Widget „Cockpit“ in die App-Gruppe und stößt das Widget an.
/// Das Widget selbst fragt nie bei Todoist nach und kennt den Schlüssel nicht.
enum WidgetBridge {
    /// Baut den Inhalt aus dem, was die App gerade weiß. Gleiche Zahlen wie in den Karten auf „Heute“.
    @MainActor
    static func content(todoist: TodoistModel, calendar: CalendarModel, shopping: ShoppingController) -> WidgetContent {
        let today = Calendar.current.startOfDay(for: Date())
        var faellig: Int?
        var rueckfragen: Int?
        if todoist.hasToken && todoist.loaded {
            faellig = todoist.sorted(today: today)
                .filter { !todoist.done.contains($0.id) && todoist.moved[$0.id] == nil }
                .count
            rueckfragen = todoist.questions.count
        }

        let events = calendar.events
            .filter { !$0.allDay }
            .map { WidgetEvent(title: $0.title, timeText: $0.timeText, start: $0.start, end: $0.end) }

        return WidgetContent(faellig: faellig, rueckfragen: rueckfragen, events: events,
                             shopText: shopText(shopping))
    }

    /// Dieselbe Zeile wie die Einkauf-Kachel auf „Heute“.
    @MainActor
    private static func shopText(_ shopping: ShoppingController) -> String {
        let shop = shopping.selectedShop
        if !shopping.authorized { return "Kein Zugriff auf Erinnerungen" }
        if shopping.shops.isEmpty {
            // Erinnerungen noch nicht gelesen: den letzten Stand behalten statt „Liste fehlt“ zu schreiben.
            return WidgetStore.read()?.content.shopText ?? "\(shop) · wird geladen"
        }
        if !shopping.listFound { return "\(shop) · Liste fehlt" }
        if shopping.open.isEmpty { return "\(shop) · alles erledigt" }
        return "\(shop) · \(shopping.open.count) offen"
    }

    /// Schreibt den Stand mit der aktuellen Uhrzeit und lädt das Widget neu.
    static func publish(_ content: WidgetContent) {
        guard WidgetStore.write(WidgetSnapshot(content: content, stand: Date())) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.cockpit)
    }

    private static let timeFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// Text für die Einstellungen: ob die App-Gruppe da ist und was zuletzt geschrieben wurde.
    static var statusText: String {
        let found = AppGroup.id ?? "keine gefunden"
        guard let snapshot = WidgetStore.read() else {
            return "Fehler · Kennung: \(found)\nNoch nichts geschrieben"
        }
        func number(_ value: Int?) -> String { value.map { String($0) } ?? "–" }
        let content = snapshot.content
        return "ok · Kennung: \(found)\nStand: \(timeFormat.string(from: snapshot.stand))\n"
            + "Fällig: \(number(content.faellig)) · Rückfragen: \(number(content.rueckfragen)) · Termine: \(content.events.count)"
    }
}
