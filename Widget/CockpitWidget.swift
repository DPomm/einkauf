import SwiftUI
import WidgetKit

/// Seit Build 20: Home-Bildschirm-Widget „Cockpit“, nur mittlere Größe.
/// Es fragt nie bei Todoist nach. Die App schreibt den Stand in die App-Gruppe (`WidgetBridge`),
/// das Widget zeigt ihn. „Stand“ in der Kopfzeile sagt, wann.

struct CockpitEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct CockpitProvider: TimelineProvider {
    /// Beispiel für Galerie und Platzhalter.
    static var sample: WidgetSnapshot {
        let now = Date()
        let event = WidgetEvent(title: "Dienstbesprechung", timeText: "18:00",
                                start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200))
        let content = WidgetContent(faellig: 5, rueckfragen: 1, events: [event], shopText: "Rewe · 7 offen")
        return WidgetSnapshot(content: content, stand: now)
    }

    func placeholder(in context: Context) -> CockpitEntry {
        CockpitEntry(date: Date(), snapshot: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (CockpitEntry) -> Void) {
        completion(CockpitEntry(date: Date(), snapshot: context.isPreview ? Self.sample : WidgetStore.read()))
    }

    /// Ein Eintrag jetzt, einer zu Beginn und Ende jedes Termins von heute, einer um Mitternacht
    /// und einer, wenn der Stand 12 Stunden alt wird. Neuladen spätestens nach 30 Minuten.
    func getTimeline(in context: Context, completion: @escaping (Timeline<CockpitEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetStore.read()
        var dates: Set<Date> = [now]
        if let snapshot {
            for event in snapshot.content.events {
                if event.start > now { dates.insert(event.start) }
                if event.end > now { dates.insert(event.end) }
            }
            let old = snapshot.stand.addingTimeInterval(CockpitView.oldAfter)
            if old > now { dates.insert(old) }
        }
        if let midnight = Calendar.current.nextDate(after: now,
                                                    matching: DateComponents(hour: 0, minute: 0),
                                                    matchingPolicy: .nextTime) {
            dates.insert(midnight)
        }
        let entries = dates.sorted().prefix(40).map { CockpitEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: Array(entries), policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

struct CockpitView: View {
    let entry: CockpitEntry

    /// Älter als 12 Stunden: „Stand“ wird orange und bekommt „· alt“.
    static let oldAfter: TimeInterval = 12 * 3600

    private static let orange = Color(red: 0xC9 / 255, green: 0x7B / 255, blue: 0x1E / 255)

    private static let timeFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "d.M. HH:mm"
        return formatter
    }()

    private var content: WidgetContent? { entry.snapshot?.content }

    /// Stand der App: „Stand 20:58“, nach Mitternacht „Gestern 20:58“, noch älter „Stand 14.12. 20:58“.
    private var standText: String {
        guard let stand = entry.snapshot?.stand else { return "kein Stand" }
        let calendar = Calendar.current
        var text: String
        if calendar.isDate(stand, inSameDayAs: entry.date) {
            text = "Stand " + Self.timeFormat.string(from: stand)
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: entry.date),
                  calendar.isDate(stand, inSameDayAs: yesterday) {
            text = "Gestern " + Self.timeFormat.string(from: stand)
        } else {
            text = "Stand " + Self.dayFormat.string(from: stand)
        }
        if isOld { text += " · alt" }
        return text
    }

    private var isOld: Bool {
        guard let stand = entry.snapshot?.stand else { return false }
        return entry.date.timeIntervalSince(stand) > Self.oldAfter
    }

    private func number(_ value: Int?) -> String {
        value.map { String($0) } ?? "–"
    }

    /// Nächster Termin heute, der zum Zeitpunkt des Eintrags noch nicht zu Ende ist.
    private var eventText: String {
        guard let snapshot = entry.snapshot else { return "Cockpit einmal öffnen" }
        // Der Stand ist von einem anderen Tag: die Termine darin gelten nicht mehr.
        guard Calendar.current.isDate(snapshot.stand, inSameDayAs: entry.date) else {
            return "Termine nach dem Öffnen"
        }
        let next = snapshot.content.events
            .filter { $0.end > entry.date }
            .min(by: { $0.start < $1.start })
        guard let next else { return "Heute keine Termine mehr" }
        return "\(next.timeText) · \(next.title)"
    }

    var body: some View {
        let questions = content?.rueckfragen
        let asking = (questions ?? 0) > 0
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Cockpit")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(standText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isOld ? Self.orange : Theme.muted)
                    .lineLimit(1)
            }
            .frame(height: 18)

            HStack(spacing: 8) {
                tile(value: number(content?.faellig), label: "Fällig", highlight: false)
                tile(value: number(questions), label: questions == 1 ? "Rückfrage" : "Rückfragen", highlight: asking)
            }
            .padding(.top, 6)

            line(symbol: "clock", text: eventText)
                .padding(.top, 6)
            line(symbol: "cart", text: content?.shopText ?? "–")
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func tile(value: String, label: String, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 24, weight: .heavy))
                .foregroundStyle(highlight ? Theme.green : Theme.ink)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(highlight ? Theme.green : Theme.muted)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46, alignment: .leading)
        .background(highlight ? Theme.greenSoft : Theme.background,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func line(symbol: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .frame(width: 15)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(height: 19, alignment: .leading)
    }
}

struct CockpitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.cockpit, provider: CockpitProvider()) { entry in
            CockpitView(entry: entry)
                .containerBackground(Color.white, for: .widget)
        }
        .configurationDisplayName("Cockpit")
        .description("Fällig, Rückfragen von Claude, nächster Termin und Einkauf. Der Stand kommt aus der App.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}
