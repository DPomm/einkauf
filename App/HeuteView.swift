import SwiftUI
import UIKit

/// Seite „Heute“ nach dem Entwurf: Datum, Termine von heute, Einkauf-Kachel.
/// Fällig, Rückmeldungen von Claude und Inbox kommen mit späteren Builds.
struct HeuteView: View {
    @ObservedObject var calendar: CalendarModel
    @EnvironmentObject private var controller: ShoppingController
    @EnvironmentObject private var router: TabRouter

    private static let dateFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EEEE, d. MMMM"
        return formatter
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.dateFormat.string(from: calendar.day))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(red: 0x5B / 255, green: 0x66 / 255, blue: 0x76 / 255))
                    Text("Heute")
                        .font(.system(size: 30, weight: .heavy))
                }
                .padding(.top, 8)

                termine
                einkaufKachel
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .refreshable {
            await controller.reload()
            await calendar.reload()
        }
    }

    // MARK: Termine

    private var termine: some View {
        InfoCard {
            CardLabel(text: calendar.events.isEmpty ? "Termine" : "Termine · \(calendar.events.count)")
            switch calendar.access {
            case .denied:
                Text("Kein Zugriff auf den Kalender. Einstellungen → Einkauf → Kalender → Vollzugriff.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 8)
            case .unknown:
                Text("Kalender wird geladen …")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 8)
            case .granted:
                if calendar.events.isEmpty {
                    Text("Heute keine Termine.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 8)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(calendar.events) { event in
                            EventRow(event: event)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    // MARK: Einkauf-Kachel

    private var einkaufText: String {
        let shop = controller.selectedShop
        if !controller.authorized { return "Kein Zugriff auf Erinnerungen" }
        if !controller.listFound { return "\(shop) · Liste fehlt" }
        if controller.open.isEmpty { return "\(shop) · alles erledigt" }
        return "\(shop) · \(controller.open.count) offen"
    }

    private var einkaufKachel: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            router.tab = .einkauf
        } label: {
            InfoCard {
                CardLabel(text: "Einkauf")
                HStack(alignment: .center) {
                    Text(einkaufText)
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.faded)
                }
                .padding(.top, 4)
                if controller.shopping {
                    Text("Einkauf läuft")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.green)
                        .padding(.top, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Öffnet den Einkauf")
    }
}

/// Eine Zeile im Termin-Kasten: Uhrzeit fett links, Titel, Kalendername klein rechts.
struct EventRow: View {
    let event: DayEvent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(event.timeText)
                .font(.system(size: event.timeText.count > 5 ? 13 : 15, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 68, alignment: .leading)
            Text(event.title)
                .font(.system(size: 15))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Circle().fill(event.calendarColor).frame(width: 7, height: 7)
                Text(event.calendarName)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: 110, alignment: .trailing)
        }
        .opacity(event.past ? 0.45 : 1)
    }
}
