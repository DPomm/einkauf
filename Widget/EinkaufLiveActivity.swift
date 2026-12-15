import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct EinkaufWidgetBundle: WidgetBundle {
    var body: some Widget {
        EinkaufLiveActivity()
        CockpitProbeWidget()
    }
}

struct EinkaufLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EinkaufAttributes.self) { context in
            LockScreenView(shop: context.attributes.listName, state: context.state)
                .padding(14)
                .activityBackgroundTint(Theme.background)
                .activitySystemActionForegroundColor(Theme.ink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.openCount) offen", systemImage: "cart.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.green)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.listName)
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ItemButtons(items: Array(context.state.openItems.prefix(3)), onDark: true)
                }
            } compactLeading: {
                Image(systemName: "cart.fill").foregroundStyle(Theme.green)
            } compactTrailing: {
                Text("\(context.state.openCount)").foregroundStyle(Theme.green)
            } minimal: {
                Text("\(context.state.openCount)").foregroundStyle(Theme.green)
            }
        }
    }
}

struct LockScreenView: View {
    let shop: String
    let state: EinkaufAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(shop)
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(state.openCount == 0
                     ? "alles erledigt"
                     : "\(state.openCount) offen · \(state.doneCount) erledigt")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                Button(intent: RefreshIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.muted)
                        .padding(.leading, 6)
                }
                .buttonStyle(.plain)
            }

            if state.openCount == 0 {
                Label("Fertig!", systemImage: "checkmark.seal.fill")
                    .font(.title3.bold())
                    .foregroundStyle(Theme.green)
            } else {
                ItemButtons(items: state.openItems, onDark: false)
                    .padding(.vertical, 2)
                    .padding(.horizontal, 12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

/// Jede Zeile ist ein Knopf, der den Artikel direkt in Erinnerungen abhakt.
struct ItemButtons: View {
    let items: [EinkaufAttributes.Item]
    /// Dynamic Island hat einen schwarzen Hintergrund.
    var onDark = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                Button(intent: ToggleItemIntent(itemID: item.id)) {
                    HStack(spacing: 12) {
                        Circle()
                            .strokeBorder(onDark ? Color.white.opacity(0.6) : Theme.faded, lineWidth: 2)
                            .frame(width: 20, height: 20)
                        Text(item.title)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(onDark ? Color.white : Theme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let quantity = item.quantity {
                            Text("\(quantity)")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(onDark ? Color.white : Theme.ink)
                        }
                    }
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
