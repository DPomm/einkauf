import EventKit
import SwiftUI
import UIKit

/// Die Bereiche der Tab-Leiste. „Dateien“ ist noch grau und nicht antippbar.
enum AppTab: Hashable {
    case heute, projekte, dateien, einkauf
}

/// Merkt sich den offenen Bereich. Die Mitteilung am Laden schaltet auf „Einkauf“.
@MainActor
final class TabRouter: ObservableObject {
    static let shared = TabRouter()

    /// Läuft gerade ein Einkauf, öffnet die App direkt im Einkauf, sonst in „Heute“.
    @Published var tab: AppTab = LiveActivityManager.isRunning ? .einkauf : .heute
}

/// Rahmen der App: Inhalt des gewählten Bereichs und die Tab-Leiste unten.
struct RootView: View {
    @EnvironmentObject private var controller: ShoppingController
    @EnvironmentObject private var router: TabRouter
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var calendar = CalendarModel()
    @StateObject private var todoist = TodoistModel()
    @State private var keyboardShown = false

    var body: some View {
        Group {
            switch router.tab {
            case .heute, .dateien:
                HeuteView(calendar: calendar, todoist: todoist)
            case .projekte:
                ProjekteView()
            case .einkauf:
                EinkaufView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Beim Tippen (z. B. Artikel hinzufügen) verschwindet die Leiste,
            // damit das Eingabefeld direkt über der Tastatur sitzt.
            if !keyboardShown {
                TabBar(tab: $router.tab)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .preferredColorScheme(.light)
        .task {
            // Erst Erinnerungen, dann Kalender: so kommen die beiden Erlaubnis-Fragen nacheinander.
            await controller.setup()
            await calendar.setup()
            await todoist.reload()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reloadAll() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            Task { await reloadAll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { await calendar.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
    }

    private func reloadAll() async {
        await controller.reload()
        await calendar.reload()
        await todoist.reload()
    }
}

// MARK: Tab-Leiste

struct TabBar: View {
    @Binding var tab: AppTab

    var body: some View {
        HStack(spacing: 0) {
            item(.heute, title: "Heute", symbol: "sun.max")
            item(.projekte, title: "Projekte", symbol: "square.stack")
            item(.dateien, title: "Dateien", symbol: "folder", enabled: false)
            item(.einkauf, title: "Einkauf", symbol: "cart")
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background(Color.white.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func item(_ target: AppTab, title: String, symbol: String, enabled: Bool = true) -> some View {
        let selected = tab == target
        return Button {
            guard tab != target else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            tab = target
        } label: {
            VStack(spacing: 3) {
                Image(systemName: selected ? "\(symbol).fill" : symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .bold : .semibold))
            }
            .foregroundStyle(!enabled ? Theme.faded.opacity(0.6) : selected ? Theme.ink : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(enabled ? title : "\(title), noch nicht verfügbar")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Projekte (Platzhalter)

struct ProjekteView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Projekte")
                    .font(.system(size: 30, weight: .heavy))
                    .padding(.top, 8)
                InfoCard {
                    CardLabel(text: "Noch nicht da")
                    Text("Kommt mit einem der nächsten Builds.")
                        .font(.system(size: 17, weight: .bold))
                        .padding(.top, 4)
                    Text("Die Projekte werden aus deinem Vault gelesen. Dafür muss zuerst der Abgleich mit der NAS stehen.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Bausteine für „Heute“ und „Projekte“

/// Kleine Überschrift in Großbuchstaben oben in einer Karte, wie im Entwurf.
struct CardLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(Theme.muted)
    }
}

/// Weiße Karte mit Innenabstand, Inhalt linksbündig.
struct InfoCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
