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
    /// Seit Build 21: Einkaufswünsche aus Todoist (@einkauf).
    @ObservedObject private var eingang = EinkaufEingang.shared
    @State private var keyboardShown = false
    /// Seit Build 18: Fenster hinter dem Plus-Knopf, Einstellungen (ohne Todoist-Schlüssel), Bestätigung.
    @State private var quickOpen = false
    @State private var settingsOpen = false
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    /// Seit Build 21: „Rückgängig“ im Hinweis (Einkauf aus Todoist).
    @State private var toastUndo: EinkaufEingang.Announcement?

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
            VStack(spacing: 0) {
                if let toast {
                    ToastView(text: toast, undo: toastUndoAction)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if !keyboardShown {
                    TabBar(tab: $router.tab, plus: openQuick)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: toast)
        }
        .sheet(isPresented: $quickOpen) {
            AnClaudeView(todoist: todoist, shopping: controller) { message in
                showToast(message)
            }
        }
        .sheet(isPresented: $settingsOpen) {
            SettingsView(calendar: calendar, todoist: todoist)
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .preferredColorScheme(.light)
        .task {
            // Erst Erinnerungen, dann Kalender: so kommen die beiden Erlaubnis-Fragen nacheinander.
            await controller.setup()
            await calendar.setup()
            await todoist.reload()
            await eingang.run(silent: false)
            await publishWidget()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await reloadAll() }
            } else if phase == .background {
                Task { await publishWidget() }
            }
        }
        // Seit Build 20: Stand für das Widget „Cockpit“ schreiben, sobald sich eine Zahl oder ein Termin ändert,
        // und nach jedem Laden von Todoist (auch wenn sich nichts geändert hat, damit „Stand“ stimmt).
        .onChange(of: widgetContent) { _, _ in
            Task { await publishWidget() }
        }
        .onChange(of: todoist.updated) { _, _ in
            Task { await publishWidget() }
        }
        // Seit Build 21: „Aus Todoist: 3 Artikel → Rewe“ mit Rückgängig, etwa 6 Sekunden.
        .onChange(of: eingang.announcement) { _, announcement in
            guard let announcement else { return }
            showToast(announcement.text, seconds: 6, undo: announcement)
            eingang.clearAnnouncement()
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

    /// Plus-Knopf: ohne Todoist-Schlüssel zuerst die Einstellungen.
    private func openQuick() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if todoist.hasToken {
            quickOpen = true
        } else {
            settingsOpen = true
        }
    }

    /// Grüner Hinweis über der Tab-Leiste, etwa 4 Sekunden, auf jeder Seite.
    /// Seit Build 21 auf Wunsch länger und mit „Rückgängig“.
    private func showToast(_ text: String, seconds: UInt64 = 4, undo: EinkaufEingang.Announcement? = nil) {
        toastTask?.cancel()
        toast = text
        toastUndo = undo
        UIAccessibility.post(notification: .announcement, argument: text)
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            toast = nil
            toastUndo = nil
        }
    }

    /// Knopf „Rückgängig“ im Hinweis, nur wenn der Hinweis vom Einkauf aus Todoist stammt.
    private var toastUndoAction: (() -> Void)? {
        guard let pending = toastUndo else { return nil }
        return { undoEinkauf(pending) }
    }

    /// „Rückgängig“ im Hinweis: Artikel wieder aus der Liste, Aufgabe in Todoist wieder offen.
    private func undoEinkauf(_ announcement: EinkaufEingang.Announcement) {
        toastTask?.cancel()
        toast = nil
        toastUndo = nil
        Task {
            await eingang.undo(announcement)
            showToast("Zurückgenommen · Aufgabe wieder offen")
        }
    }

    private func reloadAll() async {
        await controller.reload()
        await calendar.reload()
        await todoist.reload()
        await eingang.run(silent: false)
        await publishWidget()
    }

    /// Was das Widget „Cockpit“ gerade zeigen würde (Zahlen wie in den Karten auf „Heute“).
    @MainActor
    private var widgetContent: WidgetContent {
        WidgetBridge.content(todoist: todoist, calendar: calendar, shopping: controller)
    }

    @MainActor
    private func publishWidget() {
        WidgetBridge.publish(widgetContent)
    }
}

// MARK: Tab-Leiste

struct TabBar: View {
    @Binding var tab: AppTab
    /// Seit Build 18: Plus-Knopf „An Claude“ in der Mitte.
    var plus: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            item(.heute, title: "Heute", symbol: "sun.max")
            item(.projekte, title: "Projekte", symbol: "square.stack")
            plusButton
            item(.dateien, title: "Dateien", symbol: "folder", enabled: false)
            item(.einkauf, title: "Einkauf", symbol: "cart")
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background(Color.white.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    /// Grüner Kreis mit Papierflieger, ragt etwas über die Leiste hinaus.
    private var plusButton: some View {
        Button(action: plus) {
            Image(systemName: "paperplane.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Theme.green, in: Circle())
                .shadow(color: Theme.ink.opacity(0.22), radius: 6, y: 3)
                .frame(maxWidth: .infinity)
                .padding(.top, -20)
                .padding(.bottom, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("An Claude")
        .accessibilityHint("Auftrag an Claude, Aufgabe oder Einkauf diktieren oder tippen")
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

// MARK: Bestätigung über der Tab-Leiste (seit Build 18)

struct ToastView: View {
    let text: String
    /// Seit Build 21: Knopf „Rückgängig“ rechts (nur beim Einkauf aus Todoist).
    var undo: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .bold))
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
            Spacer(minLength: 0)
            if let undo {
                Button(action: undo) {
                    Text("Rückgängig")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding(.trailing, undo == nil ? 14 : 8)
        .padding(.vertical, undo == nil ? 12 : 6)
        .background(Theme.green, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: undo == nil ? .combine : .contain)
    }
}
