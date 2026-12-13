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
    /// Schon vorbei: wird blasser gezeigt.
    let past: Bool
}

/// Liest die Termine von heute aus allen Kalendern auf dem iPhone.
@MainActor
final class CalendarModel: ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var events: [DayEvent] = []
    @Published private(set) var day = Date()

    private let store = EKEventStore()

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

        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return }
        // calendars: nil heißt: alle Kalender (iCloud, Exchange, Google, Abos, Geburtstage …).
        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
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
                past: !allDay && event.endDate <= now)
        }
        .sorted { lhs, rhs in
            if lhs.allDay != rhs.allDay { return lhs.allDay }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }
}
