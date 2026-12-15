import Foundation
import WidgetKit

/// Build 20a: schreibt eine Zahl in den gemeinsamen Speicher und stößt das Test-Widget an.
enum WidgetProbe {
    /// Zählt bei jedem Aufruf um eins hoch. Gibt true zurück, wenn die Zahl wieder lesbar ist.
    @discardableResult
    static func update() -> Bool {
        guard AppGroup.id != nil else { return false }
        let next = (WidgetStore.read()?.count ?? 0) + 1
        guard WidgetStore.write(WidgetSnapshot(count: next, stand: Date())) else { return false }
        WidgetCenter.shared.reloadAllTimelines()
        return WidgetStore.read()?.count == next
    }

    /// Text für die Einstellungen.
    static var statusText: String {
        let found = AppGroup.id ?? "keine gefunden"
        let groups = AppGroup.profileGroups
        let profile = groups.isEmpty ? "–" : groups.joined(separator: ", ")
        let count = WidgetStore.read().map { String($0.count) } ?? "–"
        let ok = AppGroup.id != nil && WidgetStore.read() != nil
        return "\(ok ? "ok" : "Fehler") · Kennung: \(found)\nProfil: \(profile)\nZahl: \(count)"
    }
}
