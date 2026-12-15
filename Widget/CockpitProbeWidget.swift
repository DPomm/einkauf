import SwiftUI
import WidgetKit

/// Build 20a: Test-Widget. Zeigt die Zahl, die die App in die App-Gruppe geschrieben hat.
struct ProbeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let groupID: String?
}

struct ProbeProvider: TimelineProvider {
    func placeholder(in context: Context) -> ProbeEntry {
        ProbeEntry(date: Date(), snapshot: nil, groupID: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ProbeEntry) -> Void) {
        completion(load())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ProbeEntry>) -> Void) {
        let next = Date().addingTimeInterval(30 * 60)
        completion(Timeline(entries: [load()], policy: .after(next)))
    }

    private func load() -> ProbeEntry {
        ProbeEntry(date: Date(), snapshot: WidgetStore.read(), groupID: AppGroup.id)
    }
}

struct ProbeView: View {
    let entry: ProbeEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cockpit · Gruppen-Test")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Theme.ink)
            if let snapshot = entry.snapshot {
                Text("\(snapshot.count)")
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundStyle(Theme.green)
                Text("von der App geschrieben um \(snapshot.stand, style: .time)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.muted)
            } else {
                Text("Keine Zahl von der App")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.red)
                Text("App öffnen und Widget neu anlegen")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.muted)
            }
            Text(entry.groupID.map { "Gruppe: \($0)" } ?? "Gruppe: nicht gefunden")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct CockpitProbeWidget: Widget {
    let kind = "CockpitProbeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ProbeProvider()) { entry in
            ProbeView(entry: entry)
                .containerBackground(Color.white, for: .widget)
        }
        .configurationDisplayName("Cockpit (Test)")
        .description("Zeigt die Zahl, die die App in die gemeinsame Gruppe schreibt.")
        .supportedFamilies([.systemMedium])
    }
}
