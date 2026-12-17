import Foundation
import UIKit

// Seit Build 21: Einkauf-Eingang über Todoist.
// Jeder Claude (Heim-PC, Büro-PC, Cloud-Nachtlauf) legt Einkaufswünsche als Todoist-Aufgabe mit dem
// Etikett @einkauf an, Titel „Laden: Artikel, Artikel (Zusatz)“. Das Cockpit holt diese Aufgaben,
// trägt die Artikel in die Erinnerungen-Liste des Ladens ein und hakt die Aufgabe erst dann ab,
// wenn alles drin steht. Der Einkauf selbst (Ordner Einkauf/) kennt Todoist dabei nicht.

/// Zerlegt den Titel einer @einkauf-Aufgabe.
enum EinkaufTitle {
    struct Parsed: Equatable {
        /// Laden-Liste (Globus, Rewe, Dienst, Drogerie) oder nil, wenn der Laden unbekannt ist.
        let shop: String?
        /// Der Laden so, wie er im Titel steht (für „Laden unbekannt: Edeka“).
        let rawShop: String?
        let items: [Item]
    }

    struct Item: Equatable {
        /// Artikel samt Zusatz, ohne Menge: „Schinken (für 8 Personen)“.
        let name: String
        let quantity: Int?
    }

    /// Ohne Doppelpunkt gilt Rewe (Abmachung 16.12.2026).
    static let defaultShop = "Rewe"

    /// Bekannte Läden, klein geschrieben. Rossmann und dm sind die Drogerie.
    private static let shops: [String: String] = [
        "globus": "Globus",
        "rewe": "Rewe",
        "dienst": "Dienst",
        "drogerie": "Drogerie",
        "rossmann": "Drogerie",
        "dm": "Drogerie"
    ]

    static func shop(named raw: String) -> String? {
        shops[raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping.lowercased()]
    }

    static func parse(_ title: String) -> Parsed {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var rawShop: String?
        var body = text
        // Laden vor dem ersten Doppelpunkt – nur, wenn der Doppelpunkt vor jeder Klammer steht
        // und davor ein kurzes Wort steht (sonst gehört er zum Artikel).
        if let colon = text.firstIndex(of: ":") {
            let before = String(text[..<colon]).trimmingCharacters(in: .whitespaces)
            let paren = text.firstIndex(of: "(")
            if !before.isEmpty, before.count <= 30, paren.map({ colon < $0 }) ?? true {
                rawShop = before
                body = String(text[text.index(after: colon)...])
            }
        }
        let shop: String?
        if let rawShop {
            shop = Self.shop(named: rawShop)
        } else {
            shop = defaultShop
        }

        // Zusatz in Klammern am Ende gilt für jeden Artikel.
        var suffix: String?
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasSuffix(")"), let open = matchingOpen(in: body), open > body.startIndex {
            let candidate = String(body[open...])
            let rest = String(body[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Nur abtrennen, wenn davor noch Artikel stehen.
            if !rest.isEmpty {
                suffix = candidate
                body = rest
                if body.hasSuffix(",") { body = String(body.dropLast()).trimmingCharacters(in: .whitespaces) }
            }
        }

        var items: [Item] = []
        var keys = Set<String>()
        for part in splitOutsideParentheses(body) {
            let (name, quantity) = ItemText.parse(part)
            guard !name.isEmpty else { continue }
            let full = suffix.map { name + " " + $0 } ?? name
            let key = ReminderStore.matchKey(full)
            guard keys.insert(key).inserted else { continue }
            items.append(Item(name: full, quantity: quantity))
        }
        return Parsed(shop: shop, rawShop: rawShop, items: items)
    }

    /// Index der Klammer, die zur letzten schließenden Klammer gehört.
    private static func matchingOpen(in text: String) -> String.Index? {
        var depth = 0
        var index = text.endIndex
        while index > text.startIndex {
            index = text.index(before: index)
            switch text[index] {
            case ")": depth += 1
            case "(":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
        }
        return nil
    }

    /// Trennt an Kommas, aber nicht innerhalb von Klammern: „Brot, Käse (alt, jung)“ → 2 Teile.
    private static func splitOutsideParentheses(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            switch character {
            case "(":
                depth += 1
                current.append(character)
            case ")":
                depth = max(0, depth - 1)
                current.append(character)
            case "," where depth == 0:
                parts.append(current)
                current = ""
            default:
                current.append(character)
            }
        }
        parts.append(current)
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

/// Holt @einkauf-Aufgaben aus Todoist und trägt sie in die Laden-Listen ein.
@MainActor
final class EinkaufEingang: ObservableObject {
    static let shared = EinkaufEingang()

    /// Eine Aufgabe, die nicht (ganz) übertragen werden konnte. Steht oben in der Karte „Fällig“.
    struct Problem: Identifiable, Equatable {
        enum Kind: Equatable {
            /// Laden vor dem Doppelpunkt unbekannt, z. B. „Edeka“.
            case unknownShop(String)
            /// Nicht alles eingetragen: Grund, schon eingetragen, insgesamt.
            case failed(reason: String, done: Int, total: Int)
            /// Mit „Rückgängig“ zurückgenommen: wird nicht von selbst wieder eingetragen.
            case undone
        }

        let task: DueTask
        let kind: Kind
        var id: String { task.id }
    }

    /// Bestätigung über der Tab-Leiste, mit „Rückgängig“.
    struct Announcement: Identifiable, Equatable {
        let id = UUID()
        let text: String
        /// Je Aufgabe die eingetragenen Erinnerungen.
        let entries: [Undo]

        struct Undo: Equatable {
            let taskId: String
            let reminderIds: [String]
        }

        static func == (lhs: Announcement, rhs: Announcement) -> Bool { lhs.id == rhs.id }
    }

    @Published private(set) var problems: [Problem] = []
    @Published private(set) var announcement: Announcement?

    /// Merk-Stand je Aufgabe (pro iPhone): was schon eingetragen ist, ob nur das Abhaken fehlt,
    /// ob Daniel einen Laden gewählt oder das Eintragen zurückgenommen hat.
    private struct Entry: Codable {
        var shop: String?
        var doneKeys: [String] = []
        var reminderIds: [String] = []
        var closePending = false
        var undone = false
        var date = Date()
    }

    private static let storeKey = "einkauf.eingang.stand"
    private var entries: [String: Entry]
    private var running = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storeKey),
           let stored = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = stored
        } else {
            entries = [:]
        }
    }

    private func saveEntries() {
        // Einträge älter als 14 Tage verwerfen.
        let limit = Date().addingTimeInterval(-14 * 24 * 3600)
        entries = entries.filter { $0.value.date > limit }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }

    /// Holt alle offenen @einkauf-Aufgaben und überträgt sie. `silent`: ohne Bestätigung
    /// (Laden-Erkennung im Hintergrund). Ohne Netz oder ohne Todoist-Schlüssel passiert nichts.
    func run(silent: Bool) async {
        guard !running, let token = TodoistKeychain.read() else { return }
        running = true
        defer { running = false }
        let client = TodoistClient(token: token)
        let tasks: [DueTask]
        do {
            tasks = try await client.openTasks(label: TodoistClient.einkaufLabel)
        } catch {
            return
        }
        let shopping = ShoppingController.shared
        var newProblems: [Problem] = []
        var undo: [Announcement.Undo] = []
        var addedPerShop: [(shop: String, count: Int)] = []
        var skipped = 0
        let openIds = Set(tasks.map { $0.id })

        for task in tasks {
            // Wiederkehrende überspringen: Abhaken würde nur ein Vorkommen erledigen.
            if task.recurring { continue }
            var entry = entries[task.id] ?? Entry()

            if entry.undone {
                newProblems.append(Problem(task: task, kind: .undone))
                continue
            }
            if entry.closePending {
                if (try? await client.close(task.id)) != nil {
                    entries[task.id] = nil
                }
                continue
            }

            let parsed = EinkaufTitle.parse(task.title)
            guard let shop = entry.shop ?? parsed.shop else {
                newProblems.append(Problem(task: task, kind: .unknownShop(parsed.rawShop ?? "")))
                continue
            }
            guard !parsed.items.isEmpty else {
                newProblems.append(Problem(task: task, kind: .failed(reason: "Keine Artikel erkannt", done: 0, total: 0)))
                continue
            }

            let doneKeys = Set(entry.doneKeys)
            let missing = parsed.items.filter { !doneKeys.contains(ReminderStore.matchKey($0.name)) }
            let outcome = await shopping.importItems(missing.map { (name: $0.name, quantity: $0.quantity) },
                                                     to: shop)
            let addedNames = outcome.added.map { $0.name }
            entry.doneKeys += (addedNames + outcome.skipped).map { ReminderStore.matchKey($0) }
            entry.reminderIds += outcome.added.map { $0.id }
            entry.date = Date()
            if !outcome.added.isEmpty { addedPerShop.append((shop: shop, count: outcome.added.count)) }
            skipped += outcome.skipped.count

            if !outcome.failed.isEmpty {
                let done = parsed.items.count - outcome.failed.count
                newProblems.append(Problem(task: task,
                                           kind: .failed(reason: outcome.reason ?? "Speichern in Erinnerungen hat nicht geklappt",
                                                         done: done, total: parsed.items.count)))
                entries[task.id] = entry
                continue
            }

            // Alles drin: erst jetzt abhaken.
            undo.append(Announcement.Undo(taskId: task.id, reminderIds: entry.reminderIds))
            if (try? await client.close(task.id)) != nil {
                entries[task.id] = nil
            } else {
                entry.closePending = true
                entries[task.id] = entry
            }
        }

        // Merk-Stand von Aufgaben, die es nicht mehr offen gibt, aufräumen (außer „nur Abhaken fehlt“).
        for id in entries.keys where !openIds.contains(id) && entries[id]?.closePending != true {
            entries[id] = nil
        }
        saveEntries()
        problems = newProblems

        guard !silent, !undo.isEmpty else { return }
        announcement = Announcement(text: Self.summary(addedPerShop, skipped: skipped), entries: undo)
    }

    /// „Aus Todoist: 3 Artikel → Rewe“, „Aus Todoist: 3 → Rewe, 2 → Globus“, dazu „· 1 schon auf der Liste“.
    private static func summary(_ added: [(shop: String, count: Int)], skipped: Int) -> String {
        var perShop: [String: Int] = [:]
        var order: [String] = []
        for (shop, count) in added {
            if perShop[shop] == nil { order.append(shop) }
            perShop[shop, default: 0] += count
        }
        var text: String
        if order.isEmpty {
            text = "Aus Todoist: alles schon auf der Liste"
        } else if order.count == 1, let shop = order.first {
            let count = perShop[shop] ?? 0
            text = "Aus Todoist: \(count) Artikel → \(shop)"
        } else {
            text = "Aus Todoist: " + order.map { "\(perShop[$0] ?? 0) → \($0)" }.joined(separator: ", ")
        }
        if skipped > 0 && !order.isEmpty {
            text += " · \(skipped) schon auf der Liste"
        }
        return text
    }

    /// „Rückgängig“: entfernt die eingetragenen Erinnerungen und öffnet die Aufgaben wieder.
    /// Sie werden danach nicht von selbst wieder eingetragen (Zeile „zurückgenommen“ unter „Fällig“).
    func undo(_ announcement: Announcement) async {
        if self.announcement == announcement { self.announcement = nil }
        let ids = announcement.entries.flatMap { $0.reminderIds }
        await ShoppingController.shared.removeImported(ids: ids)
        guard let token = TodoistKeychain.read() else { return }
        let client = TodoistClient(token: token)
        for item in announcement.entries {
            try? await client.reopen(item.taskId)
            var entry = Entry()
            entry.undone = true
            entries[item.taskId] = entry
        }
        saveEntries()
        UISelectionFeedbackGenerator().selectionChanged()
        await run(silent: true)
    }

    /// Laden-Chip unter „Fällig“: Laden festlegen (oder Zurückgenommenes erneut eintragen) und übertragen.
    func assign(_ problem: Problem, shop: String) async {
        var entry = entries[problem.id] ?? Entry()
        if entry.undone {
            entry = Entry()
        }
        entry.shop = shop
        entry.date = Date()
        entries[problem.id] = entry
        saveEntries()
        await run(silent: false)
    }

    /// Die Bestätigung wurde gezeigt.
    func clearAnnouncement() {
        announcement = nil
    }
}
