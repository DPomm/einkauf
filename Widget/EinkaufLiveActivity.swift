import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct EinkaufWidgetBundle: WidgetBundle {
    var body: some Widget {
        EinkaufLiveActivity()
    }
}

struct EinkaufLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EinkaufAttributes.self) { context in
            LockScreenView(state: context.state)
                .padding(14)
                .activitySystemActionForegroundColor(.green)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.openCount) offen", systemImage: "cart.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.doneCount) erledigt")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ItemButtons(items: Array(context.state.openItems.prefix(3)))
                }
            } compactLeading: {
                Image(systemName: "cart.fill").foregroundStyle(.green)
            } compactTrailing: {
                Text("\(context.state.openCount)").foregroundStyle(.green)
            } minimal: {
                Text("\(context.state.openCount)").foregroundStyle(.green)
            }
        }
    }
}

struct LockScreenView: View {
    let state: EinkaufAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Einkauf", systemImage: "cart.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Spacer()
                Text(state.openCount == 0
                     ? "Alles erledigt"
                     : "\(state.openCount) offen · \(state.doneCount) erledigt")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(intent: RefreshIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.bold())
                        .padding(.leading, 6)
                }
                .buttonStyle(.plain)
            }

            if state.openCount == 0 {
                Label("Fertig!", systemImage: "checkmark.seal.fill")
                    .font(.title3.bold())
                    .foregroundStyle(.green)
            } else {
                ItemButtons(items: state.openItems)
                let rest = state.openCount - state.openItems.count
                if rest > 0 {
                    Text("+ \(rest) weitere")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Jede Zeile ist ein Knopf, der den Artikel direkt in Erinnerungen abhakt.
struct ItemButtons: View {
    let items: [EinkaufAttributes.Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(items) { item in
                Button(intent: ToggleItemIntent(itemID: item.id)) {
                    HStack(spacing: 10) {
                        Image(systemName: "circle")
                            .font(.title3)
                        Text(item.title)
                            .font(.body)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
