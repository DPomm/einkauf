import EventKit
import SwiftUI
import UIKit

/// Ein Termin von heute, fertig für die Anzeige.
struct DayEvent: Identifiable, Hashable {
    let id: String
    let title: String
    /// „09:00“, „ganztägig“ oder „bis 11:00“ (wenn der Termin gestern begann).
    let timeText: String
    let calendarName: String
    let calendarColor: Color
    let allDay: Bool
    let start: Date
    /// Seit Build 20: Ende des Termins (für das Widget).
    let end: Date
    /// Schon vorbei: wird blasser gezeigt.
    let past: Bool
}

/// Ein Kalender in der Auswahl.
struct CalendarChoice: Identifiable, Hashable {
    let id: String
    let title: String
    /// Konto, z. B. „iCloud“ oder eine E-Mail-Adresse.
    let account: String
    let color: Color
}

/// Liest die Termine von heute aus den gewählten Kalendern auf dem iPhone.
@MainActor
final class CalendarModel: ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var events: [DayEvent] = []
    @Published private(set) var day = Date()
    /// Alle Kalender auf dem iPhone, für die Auswahl.
    @Published private(set) var choices: [CalendarChoice] = []
    /// Gewählte Kalender. nil heißt: noch nie ausgewählt, also alle.
    @Published private(set) var selectedIDs: Set<String>? = CalendarModel.loadSelection()

    private let store = EKEventStore()
    private static let selectionKey = "selectedCalendarIDs"

    private static func loadSelection() -> Set<String>? {
        (UserDefaults.standard.array(forKey: selectionKey) as? [String]).map(Set.init)
    }

    func isSelected(_ id: String) -> Bool {
        selectedIDs?.contains(id) ?? true
    }

    /// Kein einziger vorhandener Kalender ist eingeschaltet.
    var noneSelected: Bool {
        !choices.isEmpty && !choices.contains { isSelected($0.id) }
    }

    func setSelected(_ on: Bool, id: String) {
        var set = selectedIDs ?? Set(choices.map(\.id))
        if on { set.insert(id) } else { set.remove(id) }
        saveSelection(set)
    }

    func selectAll(_ on: Bool) {
        saveSelection(on ? Set(choices.map(\.id)) : [])
    }

    private func saveSelection(_ set: Set<String>) {
        selectedIDs = set
        UserDefaults.standard.set(Array(set), forKey: Self.selectionKey)
        Task { await reload() }
    }

    private static let timeFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    func setup() async {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await store.requestFullAccessToEvents()
            store.refreshSourcesIfNecessary()
        }
        await reload()
    }

    func reload() async {
        let now = Date()
        day = now
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            access = EKEventStore.authorizationStatus(for: .event) == .notDetermined ? .unknown : .denied
            events = []
            return
        }
        access = .granted

        let allCalendars = store.calendars(for: .event)
        choices = allCalendars.map { cal in
            CalendarChoice(id: cal.calendarIdentifier,
                           title: cal.title,
                           account: cal.source?.title ?? "Sonstige",
                           color: Color(cgColor: cal.cgColor ?? UIColor.gray.cgColor))
        }
        .sorted { lhs, rhs in
            lhs.account != rhs.account
                ? lhs.account.localizedCaseInsensitiveCompare(rhs.account) == .orderedAscending
                : lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        let active = allCalendars.filter { isSelected($0.calendarIdentifier) }
        // Achtung: eine leere Liste hieße bei EventKit „alle Kalender“.
        guard !active.isEmpty else {
            events = []
            return
        }

        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return }
        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: active)
        let found = store.events(matching: predicate).filter { $0.status != .canceled }

        events = found.map { event in
            let allDay = event.isAllDay
                || (event.startDate <= dayStart && event.endDate >= dayEnd)
            let timeText: String
            if allDay {
                timeText = "ganztägig"
            } else if event.startDate < dayStart {
                timeText = "bis " + Self.timeFormat.string(from: event.endDate)
            } else {
                timeText = Self.timeFormat.string(from: event.startDate)
            }
            let start = event.startDate ?? dayStart
            return DayEvent(
                id: "\(event.calendarItemIdentifier)-\(start.timeIntervalSince1970)",
                title: (event.title?.isEmpty == false ? event.title! : "Ohne Titel"),
                timeText: timeText,
                calendarName: event.calendar?.title ?? "",
                calendarColor: Color(cgColor: event.calendar?.cgColor ?? UIColor.gray.cgColor),
                allDay: allDay,
                start: start,
                end: event.endDate ?? start,
                past: !allDay && event.endDate <= now)
        }
        .sorted { lhs, rhs in
            if lhs.allDay != rhs.allDay { return lhs.allDay }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }
}
