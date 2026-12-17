import Foundation
import Security

// Todoist für „Fällig“ auf der Seite Heute.
// Liest alles mit Datum heute oder überfällig, ohne die Etiketten „anstehend“ und „für-claude“,
// und hakt Aufgaben ab (mit Rückgängig). Der Schlüssel liegt nur im Schlüsselbund dieses iPhones.

/// Eine fällige Aufgabe, so wie „Heute“ sie zeigt.
struct DueTask: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let note: String
    let project: String
    let labels: [String]
    /// Todoist-Zählung: 4 = P1 (höchste), 1 = P4 (keine).
    let priority: Int
    /// Tagesbeginn des Fälligkeitstags.
    let day: Date
    /// Uhrzeit, falls die Aufgabe eine hat.
    let time: Date?
    let recurring: Bool
    let order: Int
    /// Fälligkeit, wie Todoist sie liefert – zum Verschieben und Zurückholen.
    /// Optional, damit der gespeicherte Stand aus Build 12 lesbar bleibt.
    var dueRaw: String? = nil
    var dueString: String? = nil
    var dueLang: String? = nil
    var dueTimezone: String? = nil
    /// Seit Build 15: Aufgabe ohne Datum (nur in der Liste „Für Claude“). `day` ist dann bedeutungslos.
    var undated: Bool? = nil
    /// Seit Build 15: Zeitpunkt des Anlegens, zum Sortieren der Liste „Für Claude“ (neueste oben).
    var added: Date? = nil
    /// Seit Build 17: Zahl der Kommentare, wie Todoist sie meldet (nil = unbekannt).
    var noteCount: Int? = nil

    var isUndated: Bool { undated == true }

    func overdue(today: Date) -> Bool { day < today }

    /// Dieselbe Aufgabe mit neuem Tag (und ggf. neuer Uhrzeit).
    func moved(day: Date, time: Date?, raw: String) -> DueTask {
        var copy = DueTask(id: id, title: title, note: note, project: project, labels: labels,
                           priority: priority, day: day, time: time, recurring: recurring, order: order)
        copy.dueRaw = raw
        copy.dueString = dueString
        copy.dueLang = dueLang
        copy.dueTimezone = dueTimezone
        copy.added = added
        copy.noteCount = noteCount
        return copy
    }

    /// Dieselbe Aufgabe mit anderen Etiketten (z. B. nach „An Claude übergeben“).
    func relabeled(_ newLabels: [String]) -> DueTask {
        var copy = DueTask(id: id, title: title, note: note, project: project, labels: newLabels,
                           priority: priority, day: day, time: time, recurring: recurring, order: order)
        copy.dueRaw = dueRaw
        copy.dueString = dueString
        copy.dueLang = dueLang
        copy.dueTimezone = dueTimezone
        copy.undated = undated
        copy.added = added
        copy.noteCount = noteCount
        return copy
    }
}

/// Ein Kommentar (in Todoist „Notiz“) an einer Aufgabe.
struct TaskComment: Identifiable, Equatable {
    let id: String
    let text: String
    let posted: Date?
    let attachment: Attachment?

    /// Anhang an einem Kommentar, z. B. ein PDF.
    struct Attachment: Equatable {
        let name: String
        let type: String?
        let url: URL
        /// true: Datei (wird geladen und in der Vorschau gezeigt); false: Weblink (öffnet Safari).
        let isFile: Bool

        var isPDF: Bool {
            type?.lowercased().contains("pdf") == true || name.lowercased().hasSuffix(".pdf")
        }
    }
}

/// Seit Build 16: eine erledigte Aufgabe mit @für-claude und Claudes Rückmeldung (letzter Kommentar).
/// Todoist kennt keinen eigenen Absender für Claude (alles läuft über Daniels Konto):
/// Die App nimmt an, dass eine erledigte @für-claude-Aufgabe Claudes Ergebnis ist.
struct ClaudeResult: Identifiable, Codable, Equatable {
    let task: DueTask
    let completed: Date
    var commentCount: Int
    /// Text des letzten Kommentars (bei reinem Anhang „Anhang: Name“), nil = keiner.
    var lastComment: String?
    var lastPosted: Date?

    var id: String { task.id }
    /// Schlüssel für „gesehen“: Wird dieselbe Aufgabe später erneut erledigt, gilt sie wieder als neu.
    var seenKey: String { task.id + "|" + String(Int(completed.timeIntervalSince1970)) }
}

/// Seit Build 17: Kommentare an Claude erkennen. Todoist kennt keinen eigenen Absender;
/// Abmachung: Jeder Kommentar von Claude beginnt mit „Claude:“.
enum ClaudeText {
    private static func lowered(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// true, wenn der Kommentar (nach Leerraum am Anfang) mit „Claude:“ beginnt.
    static func isFromClaude(_ text: String) -> Bool {
        lowered(text.trimmingCharacters(in: .whitespacesAndNewlines)).hasPrefix("claude:")
    }

    /// Ohne „Claude:“ und ohne folgendes „Rückfrage:“ (für die Zeile; die Aufgabenansicht zeigt alles).
    static func stripped(_ text: String) -> String {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        if lowered(rest).hasPrefix("claude:") {
            rest = String(rest.dropFirst("claude:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let marker = "rückfrage:".precomposedStringWithCanonicalMapping
        if lowered(rest).hasPrefix(marker) {
            rest = String(rest.dropFirst(marker.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return rest.isEmpty ? text : rest
    }

    /// Schlichter Text für eine Zeile: Präfix weg, Markdown ohne Zeichen, Zeilenumbrüche zu Leerzeichen.
    static func line(_ text: String) -> String {
        let short = stripped(text)
        let plain = (try? AttributedString(markdown: short,
                                          options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? short
        return plain.replacingOccurrences(of: "\n", with: " ")
    }
}

/// Seit Build 17: Stand der Kommentare einer offenen @für-claude-Aufgabe (letzter Kommentar).
struct ClaudeThread: Codable, Equatable {
    var count: Int
    var lastId: String? = nil
    /// Text des letzten Kommentars (bei reinem Anhang „Anhang: Name“).
    var lastText: String? = nil
    var lastPosted: Date? = nil

    /// Letzter Kommentar ist von Claude: Claude wartet auf Daniel.
    var fromClaude: Bool { lastText.map(ClaudeText.isFromClaude) ?? false }

    init(count: Int, lastId: String? = nil, lastText: String? = nil, lastPosted: Date? = nil) {
        self.count = count
        self.lastId = lastId
        self.lastText = lastText
        self.lastPosted = lastPosted
    }

    init(_ comments: [TaskComment]) {
        count = comments.count
        if let last = comments.last {
            lastId = last.id
            lastText = last.text.isEmpty ? "Anhang: " + (last.attachment?.name ?? "Datei") : last.text
            lastPosted = last.posted
        }
    }
}

/// Seit Build 17: eine offene @für-claude-Aufgabe, bei der Claudes Kommentar der letzte ist.
struct ClaudeQuestion: Identifiable, Equatable {
    let task: DueTask
    let thread: ClaudeThread

    var id: String { task.id }
    /// Schlüssel für „gesehen“: Jeder neue Kommentar von Claude gilt wieder als neu.
    var seenKey: String {
        task.id + "|" + (thread.lastId ?? String(Int(thread.lastPosted?.timeIntervalSince1970 ?? 0)))
    }
}

/// Ein Todoist-Projekt für die Auswahl beim Anlegen. `depth`: Einrückung für Unterprojekte.
struct TodoistProject: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let name: String
    let inbox: Bool
    var depth: Int = 0
}

/// Eingaben aus „Neue Aufgabe“.
struct NewTaskDraft {
    var title: String
    var note: String
    /// Tagesbeginn oder nil für „ohne Datum“.
    var day: Date?
    /// Uhrzeit (Stunde, Minute) oder nil für ganztägig.
    var time: DateComponents?
    /// nil = Inbox.
    var projectId: String?
    /// Setzt das Etikett @für-claude.
    var forClaude: Bool
    /// Seit Build 15: Kommentar, der gleich mit angelegt wird (leer = keiner).
    var comment: String = ""
    /// Seit Build 19: Foto oder PDF, das mit dem Kommentar kommt (höchstens eins).
    var attachment: PendingAttachment? = nil
}

/// Todoist-Schlüssel im Schlüsselbund. Verlässt das iPhone nicht (kein iCloud-Abgleich).
enum TodoistKeychain {
    private static let service = "de.einkaufsliste.einkauf.todoist"
    private static let account = "api-token"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else { return nil }
        return token
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        delete()
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

enum TodoistError: Error {
    case unauthorized
    case http(Int)
    case network
    case rejected
    case recurrenceLost
    case labelFailed
    /// Seit Build 16 („Zurück an Claude“).
    case reopenFailed
    case commentMissing
    /// Seit Build 19 (Anhänge).
    case tooLarge
    case uploadFailed

    var text: String {
        switch self {
        case .unauthorized: return "Todoist-Schlüssel ungültig. Zahnrad → Todoist."
        case .http(let code): return "Todoist antwortet mit Fehler \(code)."
        case .network: return "Keine Verbindung zu Todoist."
        case .rejected: return "Todoist hat die Änderung abgelehnt."
        case .recurrenceLost: return "Die Wiederholung wäre verloren gegangen. Nichts verschoben."
        case .labelFailed: return "Kommentar gesendet, aber @für-claude wurde nicht gesetzt."
        case .reopenFailed: return "Kommentar gesendet, aber die Aufgabe wurde nicht wieder geöffnet."
        case .commentMissing: return "Wieder geöffnet, aber der Kommentar fehlt."
        case .tooLarge: return "Die Datei ist zu groß. Todoist (Gratis) nimmt höchstens 5 MB je Anhang."
        case .uploadFailed: return "Der Anhang konnte nicht hochgeladen werden."
        }
    }
}

/// Die Teile der Todoist-Schnittstelle (API v1), die das Cockpit braucht.
struct TodoistClient {
    let token: String
    private static let base = "https://api.todoist.com/api/v1"
    /// Diese Etiketten erscheinen nicht unter „Fällig“.
    /// Seit Build 21 auch „einkauf“: Diese Aufgaben überträgt das Cockpit in die Einkaufslisten;
    /// was nicht klappt, zeigt „Fällig“ als eigene Problemzeile (EinkaufEingang).
    static let hiddenLabels: Set<String> = ["anstehend", "für-claude", "einkauf"]

    private struct Page<T: Decodable>: Decodable {
        let results: [T]
        let nextCursor: String?
    }

    private struct TaskDTO: Decodable {
        let id: String
        let content: String
        let description: String?
        let projectId: String?
        let labels: [String]?
        let priority: Int?
        let due: Due?
        let childOrder: Int?
        let addedAt: String?
        /// Nur bei erledigten Aufgaben (Build 16).
        let completedAt: String?
        let noteCount: Int?

        struct Due: Decodable {
            let date: String
            let datetime: String?
            let isRecurring: Bool?
            let string: String?
            let lang: String?
            let timezone: String?
        }
    }

    private struct CommentDTO: Decodable {
        let id: String
        let content: String?
        let postedAt: String?
        let isDeleted: Bool?
        let fileAttachment: FileDTO?

        struct FileDTO: Decodable {
            let fileName: String?
            let fileType: String?
            let fileUrl: String?
            let url: String?
            let resourceType: String?
        }
    }

    private struct ProjectDTO: Decodable {
        let id: String
        let name: String
        let inboxProject: Bool?
        let parentId: String?
        let childOrder: Int?
    }

    /// Projekte in Todoist-Reihenfolge, Unterprojekte direkt unter ihrem Oberprojekt.
    private static func ordered(_ dtos: [ProjectDTO]) -> [TodoistProject] {
        let ids = Set(dtos.map(\.id))
        var children: [String: [ProjectDTO]] = [:]
        for dto in dtos {
            let parent = dto.parentId.flatMap { ids.contains($0) ? $0 : nil } ?? ""
            children[parent, default: []].append(dto)
        }
        var result: [TodoistProject] = []
        func walk(_ parent: String, _ depth: Int) {
            let list = (children[parent] ?? []).sorted { ($0.childOrder ?? 0) < ($1.childOrder ?? 0) }
            for dto in list {
                result.append(TodoistProject(id: dto.id,
                                             name: dto.inboxProject == true ? "Inbox" : dto.name,
                                             inbox: dto.inboxProject == true,
                                             depth: depth))
                if depth < 6 { walk(dto.id, depth + 1) }
            }
        }
        walk("", 0)
        return result
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func request(_ path: String, query: String? = nil, method: String = "GET",
                         form: String? = nil) async throws -> Data {
        var text = Self.base + path
        if let query { text += "?" + query }
        guard let url = URL(string: text) else { throw TodoistError.network }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(form.utf8)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw TodoistError.network
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw TodoistError.unauthorized }
        guard (200..<300).contains(code) else { throw TodoistError.http(code) }
        return data
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }

    /// Alle Seiten einer Liste lesen.
    private func all<T: Decodable>(_ path: String, query: String) async throws -> [T] {
        var items: [T] = []
        var cursor: String?
        repeat {
            var q = query
            if let cursor { q += "&cursor=" + Self.encode(cursor) }
            let data = try await request(path, query: q)
            guard let page = try? Self.decoder.decode(Page<T>.self, from: data) else {
                throw TodoistError.http(0)
            }
            items += page.results
            cursor = page.nextCursor
        } while cursor != nil && items.count < 2000
        return items
    }

    /// Prüft den Schlüssel mit einer kleinen Abfrage.
    func check() async throws {
        _ = try await request("/projects", query: "limit=1")
    }

    /// Heute und überfällig, ohne die verborgenen Etiketten; dazu alle Projekte
    /// und (seit Build 15) alle offenen Aufgaben mit @für-claude, auch ohne Datum.
    /// `claude` ist nil, wenn nur diese Abfrage nicht geklappt hat – „Fällig“ kommt trotzdem.
    func dueTasks() async throws -> (tasks: [DueTask], projects: [TodoistProject], claude: [DueTask]?) {
        async let tasksCall: [TaskDTO] = all("/tasks/filter",
                                             query: "query=" + Self.encode("today | overdue") + "&lang=en&limit=200")
        async let projectsCall: [ProjectDTO] = all("/projects", query: "limit=200")
        async let claudeCall: [TaskDTO]? = claudeDTOs()
        let (tasks, projects) = try await (tasksCall, projectsCall)
        let claudeRaw = await claudeCall

        let ordered = Self.ordered(projects)
        var names: [String: String] = [:]
        for project in ordered { names[project.id] = project.name }

        let list: [DueTask] = tasks.compactMap { dto in
            guard let task = Self.makeTask(dto, names: names), !Self.isHidden(task) else { return nil }
            return task
        }
        let claude: [DueTask]? = claudeRaw.map { dtos in
            dtos.compactMap { Self.makeTask($0, names: names, allowUndated: true) }
                .filter { Self.isForClaude($0.labels) }
                .sorted { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }
        }
        return (list, ordered, claude)
    }

    /// Offene Aufgaben mit @für-claude. Die Etiketten werden zusätzlich hier geprüft,
    /// falls Todoist den Filter anders auslegt.
    private func claudeDTOs() async -> [TaskDTO]? {
        try? await all("/tasks", query: "label=" + Self.encode(Self.claudeLabel) + "&limit=200")
    }

    static let claudeLabel = "für-claude"

    /// Seit Build 21: Einkaufswünsche anderer Claudes („Rewe: Brot, Milch“).
    static let einkaufLabel = "einkauf"

    static func has(_ label: String, in labels: [String]) -> Bool {
        labels.contains { normalized($0) == normalized(label) }
    }

    /// Seit Build 21: alle offenen Aufgaben mit einem Etikett, gleich welches Projekt und Datum.
    /// Die Etiketten werden zusätzlich hier geprüft.
    func openTasks(label: String) async throws -> [DueTask] {
        let dtos: [TaskDTO] = try await all("/tasks", query: "label=" + Self.encode(label) + "&limit=200")
        return dtos.compactMap { Self.makeTask($0, names: [:], allowUndated: true) }
            .filter { Self.has(label, in: $0.labels) }
    }

    static func isForClaude(_ labels: [String]) -> Bool {
        labels.contains { normalized($0) == normalized(claudeLabel) }
    }

    // MARK: Erledigt von Claude (Build 16)

    private struct CompletedPage: Decodable {
        let items: [TaskDTO]
        let nextCursor: String?
    }

    private func completedPages(_ query: String) async throws -> [TaskDTO] {
        var items: [TaskDTO] = []
        var cursor: String?
        repeat {
            var q = query
            if let cursor { q += "&cursor=" + Self.encode(cursor) }
            let data = try await request("/tasks/completed/by_completion_date", query: q)
            guard let page = try? Self.decoder.decode(CompletedPage.self, from: data) else {
                throw TodoistError.http(0)
            }
            items += page.items
            cursor = page.nextCursor
        } while cursor != nil && items.count < 500
        return items
    }

    /// Erledigte Aufgaben mit @für-claude seit `since`, neueste zuerst.
    /// Lehnt Todoist den Filter ab, holt die App alle erledigten und prüft die Etiketten selbst.
    /// Erledigte Vorkommen noch laufender wiederkehrender Aufgaben liefert Todoist hier nicht.
    func completedForClaude(since: Date, names: [String: String])
        async throws -> [(task: DueTask, completed: Date, notes: Int?)] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        let base = "since=" + Self.encode(formatter.string(from: since))
            + "&until=" + Self.encode(formatter.string(from: Date().addingTimeInterval(120)))
            + "&limit=200"
        let dtos: [TaskDTO]
        do {
            dtos = try await completedPages(base + "&filter_query=" + Self.encode("@" + Self.claudeLabel)
                                            + "&filter_lang=en")
        } catch TodoistError.http(let code) where code == 400 {
            dtos = try await completedPages(base)
        }
        var seen = Set<String>()
        return dtos.compactMap { dto -> (task: DueTask, completed: Date, notes: Int?)? in
            guard Self.isForClaude(dto.labels ?? []), !seen.contains(dto.id),
                  let stamp = dto.completedAt.flatMap(Self.parseStamp),
                  let task = Self.makeTask(dto, names: names, allowUndated: true) else { return nil }
            seen.insert(dto.id)
            return (task, stamp, dto.noteCount)
        }
        .sorted { $0.completed > $1.completed }
    }

    /// „Zurück an Claude“: öffnet die erledigte Aufgabe wieder (item_uncomplete) und hängt den
    /// Kommentar an (note_add), beides in einem Aufruf mit festen Kennungen. Das Etikett @für-claude bleibt.
    func sendBack(_ taskId: String, text: String, attachment: PendingAttachment? = nil,
                  reopenUuid: String, noteUuid: String) async throws {
        let file = try await uploadIfNeeded(attachment)
        let commands: [[String: Any]] = [
            ["type": "item_uncomplete", "uuid": reopenUuid, "args": ["id": taskId]],
            ["type": "note_add", "uuid": noteUuid, "temp_id": "notiz-" + noteUuid,
             "args": Self.noteArgs(item: taskId, content: Self.noteContent(text, file: file), file: file)]
        ]
        let object = try await sync(commands)
        let status = object["sync_status"] as? [String: Any]
        let reopened = (status?[reopenUuid] as? String) == "ok"
        let noted = (status?[noteUuid] as? String) == "ok"
        switch (reopened, noted) {
        case (true, true): return
        case (true, false): throw TodoistError.commentMissing
        case (false, true): throw TodoistError.reopenFailed
        default: throw TodoistError.rejected
        }
    }

    /// Nur die Projekte (für „Neue Aufgabe“, falls noch keine geladen sind).
    func projects() async throws -> [TodoistProject] {
        Self.ordered(try await all("/projects", query: "limit=200"))
    }

    static func isHidden(_ task: DueTask) -> Bool {
        let hidden = Set(hiddenLabels.map(normalized))
        return task.labels.contains { hidden.contains(normalized($0)) }
    }

    /// Aufgabe aus Todoist in die Form für „Fällig“. nil ohne Datum, außer mit `allowUndated`.
    private static func makeTask(_ dto: TaskDTO, names: [String: String], allowUndated: Bool = false) -> DueTask? {
        guard let due = dto.due, let parsed = parseDue(due.datetime ?? due.date) else {
            guard allowUndated else { return nil }
            var task = DueTask(id: dto.id,
                               title: dto.content,
                               note: dto.description ?? "",
                               project: dto.projectId.flatMap { names[$0] } ?? "",
                               labels: dto.labels ?? [],
                               priority: dto.priority ?? 1,
                               day: .distantFuture,
                               time: nil,
                               recurring: false,
                               order: dto.childOrder ?? 0)
            task.undated = true
            task.added = dto.addedAt.flatMap(parseStamp)
            task.noteCount = dto.noteCount
            return task
        }
        var task = DueTask(id: dto.id,
                           title: dto.content,
                           note: dto.description ?? "",
                           project: dto.projectId.flatMap { names[$0] } ?? "",
                           labels: dto.labels ?? [],
                           priority: dto.priority ?? 1,
                           day: parsed.day,
                           time: parsed.time,
                           recurring: due.isRecurring ?? false,
                           order: dto.childOrder ?? 0)
        task.dueRaw = due.datetime ?? due.date
        task.dueString = due.string
        task.dueLang = due.lang
        task.dueTimezone = due.timezone
        task.added = dto.addedAt.flatMap(parseStamp)
        task.noteCount = dto.noteCount
        return task
    }

    /// Zeitstempel wie „2026-12-14T10:44:12.123456Z“ (mit oder ohne Bruchteile).
    static func parseStamp(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        // Ohne Zeitzone: als UTC lesen.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: String(text.prefix(19)))
    }

    /// Legt eine Aufgabe über die Sync-Schnittstelle an (item_add), auf Wunsch mit Kommentar (note_add).
    /// `uuid` und `noteUuid` bleiben bei einem Wiederholungsversuch gleich: Todoist führt denselben Befehl
    /// nur einmal aus, so entsteht nach einem Netzfehler weder eine doppelte Aufgabe noch ein doppelter Kommentar.
    /// Gibt die neue Aufgabe zurück (falls sie sich nachlesen lässt) und ob der Kommentar fehlt.
    func add(_ draft: NewTaskDraft, raw: String?, uuid: String, noteUuid: String,
             names: [String: String]) async throws -> (task: DueTask?, commentFailed: Bool) {
        let tempId = "neu-" + uuid
        var args: [String: Any] = ["content": draft.title]
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { args["description"] = note }
        if let project = draft.projectId { args["project_id"] = project }
        if draft.forClaude { args["labels"] = [Self.claudeLabel] }
        if let raw { args["due"] = ["date": raw] }
        // Anhang zuerst hochladen: Schlägt das fehl, wird noch keine Aufgabe angelegt.
        let file = try await uploadIfNeeded(draft.attachment)
        var commands: [[String: Any]] = [["type": "item_add", "uuid": uuid, "temp_id": tempId, "args": args]]
        let comment = Self.noteContent(draft.comment, file: file)
        if !comment.isEmpty {
            commands.append(["type": "note_add", "uuid": noteUuid, "temp_id": "notiz-" + noteUuid,
                             "args": Self.noteArgs(item: tempId, content: comment, file: file)])
        }
        let object = try await sync(commands)
        let status = object["sync_status"] as? [String: Any]
        guard (status?[uuid] as? String) == "ok" else { throw TodoistError.rejected }
        let commentFailed = !comment.isEmpty && (status?[noteUuid] as? String) != "ok"
        guard let mapping = object["temp_id_mapping"] as? [String: Any],
              let id = mapping[tempId] as? String,
              let fresh = try? await request("/tasks/\(Self.encode(id))"),
              let dto = try? Self.decoder.decode(TaskDTO.self, from: fresh) else { return (nil, commentFailed) }
        return (Self.makeTask(dto, names: names, allowUndated: true), commentFailed)
    }

    /// Schickt Befehle an die Sync-Schnittstelle und gibt die Antwort zurück.
    private func sync(_ commands: [[String: Any]]) async throws -> [String: Any] {
        let json = try JSONSerialization.data(withJSONObject: commands)
        let form = "commands=" + Self.encode(String(decoding: json, as: UTF8.self))
        let data = try await request("/sync", method: "POST", form: form)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TodoistError.rejected
        }
        return object
    }

    /// Alle Kommentare einer Aufgabe, älteste zuerst.
    func comments(of taskId: String) async throws -> [TaskComment] {
        let dtos: [CommentDTO] = try await all("/comments", query: "task_id=" + Self.encode(taskId) + "&limit=100")
        return dtos.compactMap { dto -> TaskComment? in
            if dto.isDeleted == true { return nil }
            var attachment: TaskComment.Attachment?
            if let file = dto.fileAttachment, let link = file.fileUrl ?? file.url, let url = URL(string: link) {
                let isFile = file.fileUrl != nil && file.resourceType != "url"
                let name = file.fileName ?? url.lastPathComponent
                attachment = .init(name: name.isEmpty ? "Anhang" : name, type: file.fileType, url: url, isFile: isFile)
            }
            let text = dto.content ?? ""
            if text.isEmpty && attachment == nil { return nil }
            return TaskComment(id: dto.id, text: text, posted: dto.postedAt.flatMap(Self.parseStamp),
                               attachment: attachment)
        }
        .sorted { ($0.posted ?? .distantPast) < ($1.posted ?? .distantPast) }
    }

    /// Schreibt einen Kommentar (note_add). Mit `labels` werden die Etiketten der Aufgabe im selben Zug
    /// ersetzt (item_update), z. B. um @für-claude zu setzen. Feste Kennungen wie beim Anlegen.
    func addComment(to taskId: String, text: String, attachment: PendingAttachment? = nil, uuid: String,
                    labels: [String]?, labelUuid: String) async throws -> TaskComment {
        let tempId = "notiz-" + uuid
        let file = try await uploadIfNeeded(attachment)
        let content = Self.noteContent(text, file: file)
        var commands: [[String: Any]] = [["type": "note_add", "uuid": uuid, "temp_id": tempId,
                                          "args": Self.noteArgs(item: taskId, content: content, file: file)]]
        if let labels {
            commands.append(["type": "item_update", "uuid": labelUuid, "args": ["id": taskId, "labels": labels]])
        }
        let object = try await sync(commands)
        let status = object["sync_status"] as? [String: Any]
        guard (status?[uuid] as? String) == "ok" else { throw TodoistError.rejected }
        if labels != nil, (status?[labelUuid] as? String) != "ok" { throw TodoistError.labelFailed }
        let id = (object["temp_id_mapping"] as? [String: Any])?[tempId] as? String ?? tempId
        return TaskComment(id: id, text: content, posted: Date(), attachment: Self.shown(file))
    }

    // MARK: Anhänge (Build 19)

    private struct UploadDTO: Decodable {
        let fileUrl: String?
        let fileName: String?
        let fileSize: Int?
        let fileType: String?
        let resourceType: String?
        let uploadState: String?
    }

    /// Text des Kommentars. Ohne Text, aber mit Anhang, trägt der Kommentar den Dateinamen.
    static func noteContent(_ text: String, file: UploadedFile?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, let file { return file.name }
        return trimmed
    }

    /// Argumente für `note_add`; mit Anhang als `file_attachment` (Angaben aus der Antwort von /uploads).
    static func noteArgs(item: String, content: String, file: UploadedFile?) -> [String: Any] {
        var args: [String: Any] = ["item_id": item, "content": content]
        if let file {
            args["file_attachment"] = ["file_name": file.name,
                                       "file_size": file.size,
                                       "file_type": file.type,
                                       "file_url": file.url,
                                       "resource_type": "file"]
        }
        return args
    }

    /// Anhang so, wie ihn die Kommentarliste zeigt (die Datei lädt erst beim Antippen).
    static func shown(_ file: UploadedFile?) -> TaskComment.Attachment? {
        guard let file, let url = URL(string: file.url) else { return nil }
        return TaskComment.Attachment(name: file.name, type: file.type, url: url, isFile: true)
    }

    private func uploadIfNeeded(_ attachment: PendingAttachment?) async throws -> UploadedFile? {
        guard let attachment else { return nil }
        return try await upload(attachment)
    }

    /// Lädt die Datei zu Todoist hoch (POST /uploads, multipart). Das Ergebnis bleibt am Anhang:
    /// Klappt danach nur der Kommentar nicht, lädt ein zweiter Versuch nicht noch einmal hoch.
    func upload(_ attachment: PendingAttachment) async throws -> UploadedFile {
        if let done = attachment.uploaded { return done }
        guard attachment.data.count <= AttachmentPrep.limit else { throw TodoistError.tooLarge }
        guard let url = URL(string: Self.base + "/uploads") else { throw TodoistError.network }
        let boundary = "cockpit-" + UUID().uuidString
        let fileName = attachment.name
            .replacingOccurrences(of: "\"", with: "'")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(attachment.mime)\r\n\r\n".utf8))
        body.append(attachment.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.upload(for: request, from: body)
        } catch {
            throw TodoistError.network
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw TodoistError.unauthorized }
        if code == 413 { throw TodoistError.tooLarge }
        guard (200..<300).contains(code) else { throw TodoistError.http(code) }
        guard let dto = try? Self.decoder.decode(UploadDTO.self, from: data),
              let link = dto.fileUrl, !link.isEmpty else { throw TodoistError.uploadFailed }
        let file = UploadedFile(url: link,
                                name: dto.fileName ?? attachment.name,
                                size: dto.fileSize ?? attachment.data.count,
                                type: dto.fileType ?? attachment.mime)
        attachment.uploaded = file
        return file
    }

    /// Lädt einen Anhang in einen Zwischenordner, damit die Vorschau ihn zeigen kann.
    /// Den Schlüssel bekommen nur Adressen von Todoist.
    func download(_ attachment: TaskComment.Attachment) async throws -> URL {
        var request = URLRequest(url: attachment.url, timeoutInterval: 60)
        if let host = attachment.url.host?.lowercased(), host == "todoist.com" || host.hasSuffix(".todoist.com") {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw TodoistError.network
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw TodoistError.unauthorized }
        guard (200..<300).contains(code) else { throw TodoistError.http(code) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Anhaenge", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = attachment.name.replacingOccurrences(of: "/", with: "-")
        if attachment.isPDF && !name.lowercased().hasSuffix(".pdf") { name += ".pdf" }
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        return file
    }

    /// Fälligkeit einer einzelnen Aufgabe frisch lesen (zur Prüfung nach dem Verschieben).
    private func due(of id: String) async throws -> TaskDTO.Due? {
        let data = try await request("/tasks/\(Self.encode(id))")
        guard let dto = try? Self.decoder.decode(TaskDTO.self, from: data) else { throw TodoistError.http(0) }
        return dto.due
    }

    /// Setzt das Datum einer Aufgabe über die Sync-Schnittstelle (item_update).
    /// Bei wiederkehrenden Aufgaben gehen Regeltext und Sprache unverändert mit,
    /// damit nur dieses Vorkommen wandert und die Wiederholung bleibt.
    private func setDue(_ task: DueTask, raw: String) async throws {
        var due: [String: Any] = ["date": raw]
        if task.recurring, let string = task.dueString, !string.isEmpty {
            due["string"] = string
            due["is_recurring"] = true
            if let lang = task.dueLang { due["lang"] = lang }
        }
        if let zone = task.dueTimezone, raw.hasSuffix("Z") { due["timezone"] = zone }
        let uuid = UUID().uuidString.lowercased()
        let command: [String: Any] = ["type": "item_update",
                                      "uuid": uuid,
                                      "args": ["id": task.id, "due": due]]
        let json = try JSONSerialization.data(withJSONObject: [command])
        let form = "commands=" + Self.encode(String(decoding: json, as: UTF8.self))
        let data = try await request("/sync", method: "POST", form: form)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["sync_status"] as? [String: Any],
              (status[uuid] as? String) == "ok" else { throw TodoistError.rejected }
    }

    /// Verschiebt auf `raw` („2026-12-14“, „2026-12-14T09:30:00“ oder mit „Z“).
    /// Wiederkehrend: danach bei Todoist nachsehen; fehlt die Regel, alten Stand zurückschreiben.
    func move(_ task: DueTask, to raw: String) async throws {
        try await setDue(task, raw: raw)
        guard task.recurring else { return }
        let fresh = try await due(of: task.id)
        let dateOK = (fresh?.datetime ?? fresh?.date)?.hasPrefix(String(raw.prefix(10))) == true
        if fresh?.isRecurring == true && dateOK { return }
        if let old = task.dueRaw { try? await setDue(task, raw: old) }
        throw TodoistError.recurrenceLost
    }

    func close(_ id: String) async throws {
        _ = try await request("/tasks/\(Self.encode(id))/close", method: "POST")
    }

    func reopen(_ id: String) async throws {
        _ = try await request("/tasks/\(Self.encode(id))/reopen", method: "POST")
    }

    private static func normalized(_ label: String) -> String {
        label.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Todoist liefert „2026-12-13“, „2026-12-13T14:30:00“ (Ortszeit)
    /// oder „2026-12-13T13:30:00Z“ (feste Zeitzone, auch mit Bruchteilen).
    static func parseDue(_ text: String) -> (day: Date, time: Date?)? {
        let calendar = Calendar.current
        if text.count == 10 {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            guard let day = formatter.date(from: text) else { return nil }
            return (calendar.startOfDay(for: day), nil)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.timeZone = text.hasSuffix("Z") ? TimeZone(identifier: "UTC") : .current
        guard let time = formatter.date(from: String(text.prefix(19))) else { return nil }
        return (calendar.startOfDay(for: time), time)
    }
}

/// Zustand von „Fällig“: Liste, Abhaken, Schlüssel, letzter Stand ohne Netz.
@MainActor
final class TodoistModel: ObservableObject {
    @Published private(set) var tasks: [DueTask] = []
    @Published private(set) var hasToken = TodoistKeychain.read() != nil
    @Published private(set) var loaded = false
    @Published private(set) var updated: Date?
    @Published private(set) var problem: String?
    /// Gerade abgehakt: bleiben bis zum nächsten Laden durchgestrichen stehen, mit „Rückgängig“.
    @Published private(set) var done: Set<String> = []
    /// Gerade in die Zukunft verschoben: bleiben bis zum nächsten Laden blass stehen, mit „Rückgängig“.
    /// Wert: die Aufgabe vor dem Verschieben und der neue Tag.
    @Published private(set) var moved: [String: (before: DueTask, day: Date)] = [:]
    /// Projekte für „Neue Aufgabe“ (Inbox zuerst, wie in Todoist).
    @Published private(set) var projects: [TodoistProject] = []
    /// Offene Aufgaben mit @für-claude (auch ohne Datum), neueste oben. „Fällig“ blendet sie aus.
    @Published private(set) var claudeTasks: [DueTask] = []
    /// Kurze Bestätigung nach „Neue Aufgabe“, z. B. „Angelegt für Mo, 14.12. · Inbox“.
    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?

    /// Seit Build 16: erledigte @für-claude-Aufgaben der letzten 7 Tage, neueste oben.
    @Published private(set) var results: [ClaudeResult] = []
    /// Letzter erfolgreicher Abruf der Rückmeldungen und ggf. der Fehler danach.
    @Published private(set) var resultsUpdated: Date?
    @Published private(set) var resultsProblem: String?
    /// Auf diesem iPhone schon angetippte Rückmeldungen (Schlüssel `ClaudeResult.seenKey`).
    @Published private(set) var seen: Set<String> = []

    /// Seit Build 17: letzter Kommentar je offener @für-claude-Aufgabe (Schlüssel: Aufgaben-ID).
    @Published private(set) var threads: [String: ClaudeThread] = [:]
    /// Auf diesem iPhone schon angetippte Rückfragen (Schlüssel `ClaudeQuestion.seenKey`).
    @Published private(set) var seenQuestions: Set<String> = []

    private static let cacheKey = "todoist.faellig.cache"
    /// nil = noch nie geladen: Was beim ersten Laden da ist, gilt dann als gesehen.
    private static let seenStoreKey = "todoist.claude.gesehen"
    /// Im Cockpit selbst abgehakte @für-claude-Aufgaben – keine Rückmeldung von Claude.
    private static let selfDoneKey = "todoist.claude.selbst"
    /// Seit Build 17. nil = noch nie geladen: Was beim ersten Laden da ist, gilt als gesehen.
    private static let seenQuestionsKey = "todoist.claude.fragen.gesehen"
    private var loading = false

    private struct Cache: Codable {
        let tasks: [DueTask]
        let date: Date
        /// Optional, damit der gespeicherte Stand aus Build 12/13 lesbar bleibt.
        var projects: [TodoistProject]? = nil
        /// Seit Build 15.
        var claude: [DueTask]? = nil
        /// Seit Build 16.
        var results: [ClaudeResult]? = nil
        var resultsDate: Date? = nil
        /// Seit Build 17.
        var threads: [String: ClaudeThread]? = nil
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            tasks = cache.tasks
            updated = cache.date
            projects = cache.projects ?? []
            claudeTasks = cache.claude ?? []
            results = cache.results ?? []
            resultsUpdated = cache.resultsDate
            threads = cache.threads ?? [:]
            loaded = true
        }
        seen = Set(UserDefaults.standard.stringArray(forKey: Self.seenStoreKey) ?? [])
        seenQuestions = Set(UserDefaults.standard.stringArray(forKey: Self.seenQuestionsKey) ?? [])
    }

    private func saveCache(date: Date) {
        let cache = Cache(tasks: tasks, date: date, projects: projects, claude: claudeTasks,
                          results: results, resultsDate: resultsUpdated, threads: threads)
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: Self.cacheKey)
        }
    }

    // MARK: Rückfragen von Claude (Build 17)

    /// Offene @für-claude-Aufgaben, deren letzter Kommentar mit „Claude:“ beginnt, neueste Rückfrage oben.
    /// Im Cockpit gerade abgehakte fallen weg.
    var questions: [ClaudeQuestion] {
        claudeTasks.compactMap { task -> ClaudeQuestion? in
            guard !done.contains(task.id), let thread = threads[task.id], thread.fromClaude else { return nil }
            return ClaudeQuestion(task: task, thread: thread)
        }
        .sorted { ($0.thread.lastPosted ?? .distantPast) > ($1.thread.lastPosted ?? .distantPast) }
    }

    func question(for taskId: String) -> ClaudeQuestion? {
        questions.first { $0.id == taskId }
    }

    var newQuestionCount: Int { questions.filter { !seenQuestions.contains($0.seenKey) }.count }

    func isNew(_ question: ClaudeQuestion) -> Bool { !seenQuestions.contains(question.seenKey) }

    func markSeen(_ question: ClaudeQuestion) {
        guard !seenQuestions.contains(question.seenKey) else { return }
        seenQuestions.insert(question.seenKey)
        UserDefaults.standard.set(Array(seenQuestions), forKey: Self.seenQuestionsKey)
    }

    /// Frisch geladene Kommentare aus der Aufgabenansicht übernehmen (z. B. Antwort in der Todoist-App).
    func updateThread(_ taskId: String, comments: [TaskComment]) {
        guard claudeTasks.contains(where: { $0.id == taskId }) else { return }
        let thread = ClaudeThread(comments)
        guard threads[taskId] != thread else { return }
        threads[taskId] = thread
        saveCache(date: updated ?? Date())
    }

    /// Eigener Kommentar an einer @für-claude-Aufgabe: Er ist jetzt der letzte, die Rückfrage ist beantwortet.
    private func noteOwnComment(_ comment: TaskComment, on taskId: String, previousCount: Int?) {
        let count = (previousCount ?? threads[taskId]?.count ?? 0) + 1
        threads[taskId] = ClaudeThread(count: count, lastId: comment.id, lastText: comment.text,
                                       lastPosted: comment.posted ?? Date())
    }

    /// Letzten Kommentar je offener @für-claude-Aufgabe lesen. Neu gelesen wird nur,
    /// wenn sich die Kommentarzahl geändert hat oder Todoist keine Zahl liefert.
    private func loadThreads(token: String) async {
        let client = TodoistClient(token: token)
        let previous = threads
        var fresh: [String: ClaudeThread] = [:]
        await withTaskGroup(of: (String, ClaudeThread?).self) { group in
            for task in claudeTasks {
                let old = previous[task.id]
                let count = task.noteCount
                group.addTask {
                    if let count {
                        if count == 0 { return (task.id, ClaudeThread(count: 0)) }
                        if let old, old.count == count { return (task.id, old) }
                    }
                    if let list = try? await client.comments(of: task.id) {
                        var thread = ClaudeThread(list)
                        // Todoists Zahl merken, damit beim nächsten Laden nicht unnötig neu gelesen wird.
                        if let count { thread.count = count }
                        return (task.id, thread)
                    }
                    return (task.id, old)
                }
            }
            for await (id, thread) in group {
                if let thread { fresh[id] = thread }
            }
        }
        threads = fresh

        let keys = Set(questions.map(\.seenKey))
        if UserDefaults.standard.stringArray(forKey: Self.seenQuestionsKey) == nil {
            seenQuestions = keys
        } else {
            seenQuestions = seenQuestions.intersection(keys)
        }
        UserDefaults.standard.set(Array(seenQuestions), forKey: Self.seenQuestionsKey)
        saveCache(date: updated ?? Date())
    }

    // MARK: Rückmeldungen von Claude (Build 16)

    /// Zahl der Rückmeldungen, die auf diesem iPhone noch nicht angetippt wurden.
    var newResultCount: Int { results.filter { !seen.contains($0.seenKey) }.count }

    func isNew(_ result: ClaudeResult) -> Bool { !seen.contains(result.seenKey) }

    func markSeen(_ result: ClaudeResult) {
        guard !seen.contains(result.seenKey) else { return }
        seen.insert(result.seenKey)
        UserDefaults.standard.set(Array(seen), forKey: Self.seenStoreKey)
    }

    private func rememberSelfDone(_ id: String, _ on: Bool) {
        var list = UserDefaults.standard.stringArray(forKey: Self.selfDoneKey) ?? []
        list.removeAll { $0 == id }
        if on { list.append(id) }
        UserDefaults.standard.set(Array(list.suffix(100)), forKey: Self.selfDoneKey)
    }

    /// Erledigte @für-claude-Aufgaben der letzten 7 Tage (heute und 6 Tage zurück) mit letztem Kommentar.
    /// Kommentare werden nur neu gelesen, wenn sich ihre Zahl geändert hat.
    private func loadResults(token: String) async {
        let client = TodoistClient(token: token)
        let calendar = Calendar.current
        let since = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: Date())) ?? Date()
        var names: [String: String] = [:]
        for project in projects { names[project.id] = project.name }
        do {
            let found = try await client.completedForClaude(since: since, names: names)
            let selfDone = Set(UserDefaults.standard.stringArray(forKey: Self.selfDoneKey) ?? [])
            var previous: [String: ClaudeResult] = [:]
            for result in results { previous[result.id] = result }

            var fresh: [ClaudeResult] = []
            await withTaskGroup(of: ClaudeResult.self) { group in
                for item in found where !selfDone.contains(item.task.id) {
                    let old = previous[item.task.id]
                    group.addTask {
                        var result = ClaudeResult(task: item.task, completed: item.completed,
                                                  commentCount: item.notes ?? 0, lastComment: nil, lastPosted: nil)
                        if let count = item.notes {
                            if count == 0 { return result }
                            if let old, old.commentCount == count, old.lastComment != nil {
                                result.lastComment = old.lastComment
                                result.lastPosted = old.lastPosted
                                return result
                            }
                        }
                        if let list = try? await client.comments(of: item.task.id) {
                            result.commentCount = list.count
                            if let last = list.last {
                                result.lastComment = last.text.isEmpty
                                    ? "Anhang: " + (last.attachment?.name ?? "Datei") : last.text
                                result.lastPosted = last.posted
                            }
                        } else if let old {
                            result.lastComment = old.lastComment
                            result.lastPosted = old.lastPosted
                        }
                        return result
                    }
                }
                for await result in group { fresh.append(result) }
            }
            fresh.sort { $0.completed > $1.completed }

            let keys = Set(fresh.map(\.seenKey))
            if UserDefaults.standard.stringArray(forKey: Self.seenStoreKey) == nil {
                seen = keys
            } else {
                seen = seen.intersection(keys)
            }
            UserDefaults.standard.set(Array(seen), forKey: Self.seenStoreKey)

            results = fresh
            resultsUpdated = Date()
            resultsProblem = nil
            saveCache(date: updated ?? Date())
        } catch let error as TodoistError {
            resultsProblem = error.text
        } catch {
            resultsProblem = TodoistError.network.text
        }
    }

    /// „Zurück an Claude“: Kommentar anhängen und die Aufgabe wieder öffnen.
    /// Sie verschwindet aus „Von Claude“ und steht wieder oben in „Für Claude“.
    /// Wirft den Fehler weiter, damit der Text stehen bleibt.
    func sendBack(_ text: String, for result: ClaudeResult, attachment: PendingAttachment? = nil,
                  reopenUuid: String, noteUuid: String) async throws {
        guard let token = TodoistKeychain.read() else { throw TodoistError.unauthorized }
        var failure: TodoistError?
        do {
            try await TodoistClient(token: token).sendBack(result.task.id, text: text, attachment: attachment,
                                                           reopenUuid: reopenUuid, noteUuid: noteUuid)
        } catch TodoistError.commentMissing {
            failure = .commentMissing
        }
        results.removeAll { $0.id == result.id }
        if !claudeTasks.contains(where: { $0.id == result.id }) { claudeTasks.insert(result.task, at: 0) }
        if failure == nil {
            noteOwnComment(TaskComment(id: noteUuid,
                                       text: TodoistClient.noteContent(text, file: attachment?.uploaded),
                                       posted: Date(),
                                       attachment: TodoistClient.shown(attachment?.uploaded)),
                           on: result.id, previousCount: result.commentCount)
        }
        saveCache(date: updated ?? Date())
        problem = nil
        showNotice(result.task.project.isEmpty ? "Zurück an Claude" : "Zurück an Claude · \(result.task.project)")
        if let failure { throw failure }
    }

    // MARK: Aufträge sauber abschließen (Build 21)

    /// Liste „Für Claude“ ohne Dauerbrenner: keine wiederkehrenden Aufgaben, keine mit Datum nach morgen.
    /// Die übrigen bleiben in Todoist, belasten die Liste aber nicht.
    func claudeQueue(today: Date) -> [DueTask] {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return claudeTasks.filter { task in
            if task.recurring { return false }
            if task.isUndated { return true }
            return task.day <= tomorrow
        }
    }

    /// Rückmeldungen, die auf diesem iPhone noch nicht geöffnet wurden (Karte „Von Claude“).
    var unreadResults: [ClaudeResult] { results.filter { !seen.contains($0.seenKey) } }

    /// „Abschließen“ einer Rückmeldung aus „Von Claude“: Die Aufgabe ist in Todoist schon erledigt;
    /// sie gilt jetzt als von Daniel abgeschlossen und erscheint nirgends mehr (auch nicht im Verlauf).
    func finish(_ result: ClaudeResult) {
        rememberSelfDone(result.id, true)
        markSeen(result)
        results.removeAll { $0.id == result.id }
        saveCache(date: updated ?? Date())
    }

    /// „Abschließen“ einer offenen Aufgabe (Rückfrage, Für Claude): in Todoist abhaken und als
    /// von Daniel abgeschlossen merken, damit sie nicht als Rückmeldung von Claude wieder auftaucht.
    func finish(_ task: DueTask) async {
        await complete(task)
        if done.contains(task.id) { rememberSelfDone(task.id, true) }
    }

    /// Überfällige zuerst (älteste oben), dann heute: mit Uhrzeit nach Uhrzeit, dann nach Priorität.
    func sorted(today: Date) -> [DueTask] {
        tasks.sorted { a, b in
            let ao = a.overdue(today: today), bo = b.overdue(today: today)
            if ao != bo { return ao }
            if a.day != b.day { return a.day < b.day }
            switch (a.time, b.time) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: break
            }
            if a.priority != b.priority { return a.priority > b.priority }
            return a.order < b.order
        }
    }

    func reload() async {
        guard let token = TodoistKeychain.read() else {
            hasToken = false
            return
        }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        var claudeLoaded = false
        do {
            let fresh = try await TodoistClient(token: token).dueTasks()
            tasks = fresh.tasks
            projects = fresh.projects
            if let claude = fresh.claude {
                claudeTasks = claude
                claudeLoaded = true
            }
            done = []
            moved = [:]
            updated = Date()
            problem = nil
            loaded = true
            saveCache(date: Date())
        } catch let error as TodoistError {
            problem = error.text
            resultsProblem = error.text
            loaded = true
            return
        } catch {
            problem = TodoistError.network.text
            resultsProblem = TodoistError.network.text
            loaded = true
            return
        }
        // Erst nach „Fällig“, damit die Projektnamen da sind; ein Fehler hier stört „Fällig“ nicht.
        // Seit Build 17 zuerst die Rückfragen (nur wenn die Liste „Für Claude“ frisch geladen ist).
        if claudeLoaded { await loadThreads(token: token) }
        await loadResults(token: token)
    }

    func complete(_ task: DueTask) async {
        guard let token = TodoistKeychain.read(), !done.contains(task.id) else { return }
        done.insert(task.id)
        do {
            try await TodoistClient(token: token).close(task.id)
            if TodoistClient.isForClaude(task.labels) { rememberSelfDone(task.id, true) }
            problem = nil
        } catch {
            done.remove(task.id)
            problem = "Abhaken hat nicht geklappt. " + ((error as? TodoistError)?.text ?? "")
        }
    }

    func undo(_ task: DueTask) async {
        guard let token = TodoistKeychain.read(), done.contains(task.id) else { return }
        done.remove(task.id)
        do {
            try await TodoistClient(token: token).reopen(task.id)
            rememberSelfDone(task.id, false)
            problem = nil
        } catch {
            done.insert(task.id)
            problem = "Rückgängig hat nicht geklappt. " + ((error as? TodoistError)?.text ?? "")
        }
    }

    /// Verschiebt auf `day`. `time`: Uhrzeit (Stunde, Minute) oder nil für ganztägig.
    /// Gibt einen Fehlertext zurück oder nil.
    func move(_ task: DueTask, to day: Date, time: DateComponents?) async -> String? {
        guard let token = TodoistKeychain.read() else { return TodoistError.unauthorized.text }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        var moment: Date?
        if let time {
            moment = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: start)
        }
        let raw = Self.raw(day: start, time: moment, fixedZone: task.dueRaw?.hasSuffix("Z") == true)
        do {
            try await TodoistClient(token: token).move(task, to: raw)
        } catch {
            return "Verschieben hat nicht geklappt. " + ((error as? TodoistError)?.text ?? "")
        }
        let today = calendar.startOfDay(for: Date())
        var after = task.moved(day: start, time: moment, raw: raw)
        after.noteCount = task.noteCount
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = after }
        // Seit Build 21: Verschieben auch in der Liste „Für Claude“.
        if let index = claudeTasks.firstIndex(where: { $0.id == task.id }) {
            claudeTasks[index] = after
            saveCache(date: updated ?? Date())
        }
        if start > today {
            moved[task.id] = (before: moved[task.id]?.before ?? task, day: start)
        } else {
            moved[task.id] = nil
        }
        problem = nil
        return nil
    }

    /// Holt eine verschobene Aufgabe auf ihr altes Datum zurück.
    func undoMove(_ task: DueTask) async {
        guard let token = TodoistKeychain.read(), let entry = moved[task.id],
              let old = entry.before.dueRaw else { return }
        let current = tasks.first { $0.id == task.id } ?? task
        do {
            try await TodoistClient(token: token).move(current, to: old)
            if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = entry.before }
            moved[task.id] = nil
            problem = nil
        } catch {
            problem = "Rückgängig hat nicht geklappt. " + ((error as? TodoistError)?.text ?? "")
        }
    }

    /// Todoist-Datumstext: „2026-12-14“, „2026-12-14T09:30:00“ (Ortszeit, mitwandernd)
    /// oder „2026-12-14T08:30:00Z“, wenn die Aufgabe eine feste Zeitzone hat.
    static func raw(day: Date, time: Date?, fixedZone: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        guard let time else {
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: day)
        }
        if fixedZone {
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        } else {
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        }
        return formatter.string(from: time)
    }

    /// Lädt die Projekte nach, falls noch keine da sind (z. B. erster Start ohne Netz).
    func loadProjectsIfNeeded() async {
        guard projects.isEmpty, let token = TodoistKeychain.read(),
              let list = try? await TodoistClient(token: token).projects() else { return }
        projects = list
    }

    /// Legt eine Aufgabe an. Wirft den Fehler weiter, damit die Eingabe stehen bleibt.
    /// Fällt sie auf heute oder früher und ist nicht verborgen, erscheint sie sofort unter „Fällig“.
    /// Gibt den Bestätigungstext zurück. Mit `announce: false` (Plus-Knopf, Build 18) erscheint er nicht
    /// als grüne Zeile auf „Fällig“, weil die Tab-Leiste ihn selbst zeigt.
    @discardableResult
    func create(_ draft: NewTaskDraft, uuid: String, noteUuid: String, announce: Bool = true) async throws -> String {
        guard let token = TodoistKeychain.read() else { throw TodoistError.unauthorized }
        let calendar = Calendar.current
        var raw: String?
        if let day = draft.day {
            let start = calendar.startOfDay(for: day)
            var moment: Date?
            if let time = draft.time {
                moment = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: start)
            }
            raw = Self.raw(day: start, time: moment, fixedZone: false)
        }
        var names: [String: String] = [:]
        for project in projects { names[project.id] = project.name }
        let result = try await TodoistClient(token: token).add(draft, raw: raw, uuid: uuid, noteUuid: noteUuid,
                                                               names: names)
        let created = result.task

        let today = calendar.startOfDay(for: Date())
        if let created, TodoistClient.isForClaude(created.labels) {
            if !claudeTasks.contains(where: { $0.id == created.id }) {
                claudeTasks.insert(created, at: 0)
                saveCache(date: updated ?? Date())
            }
        } else if let created, !created.isUndated, created.day <= today, !TodoistClient.isHidden(created),
                  !tasks.contains(where: { $0.id == created.id }) {
            tasks.append(created)
            saveCache(date: updated ?? Date())
        }
        problem = nil

        let project = draft.projectId.flatMap { id in projects.first { $0.id == id }?.name } ?? "Inbox"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        var when = "ohne Datum"
        if let day = draft.day {
            let start = calendar.startOfDay(for: day)
            if start == today {
                when = "für heute"
            } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), start == tomorrow {
                when = "für morgen"
            } else {
                formatter.dateFormat = "EE, d.M."
                when = "für " + formatter.string(from: start)
            }
            if let time = draft.time {
                when += String(format: ", %02d:%02d", time.hour ?? 0, time.minute ?? 0)
            }
        }
        var text = draft.forClaude ? "An Claude übergeben · \(project)" : "Angelegt \(when) · \(project)"
        if result.commentFailed { text += " · Kommentar fehlt" }
        if announce { showNotice(text) }
        return text
    }

    /// Kommentare einer Aufgabe frisch von Todoist.
    func comments(for task: DueTask) async throws -> [TaskComment] {
        guard let token = TodoistKeychain.read() else { throw TodoistError.unauthorized }
        return try await TodoistClient(token: token).comments(of: task.id)
    }

    /// Schreibt einen Kommentar. Mit `handOver` wird zugleich @für-claude gesetzt; die Aufgabe wandert
    /// dann aus „Fällig“ in die Liste „Für Claude“. Wirft den Fehler weiter, damit der Text stehen bleibt.
    func sendComment(_ text: String, to task: DueTask, handOver: Bool, attachment: PendingAttachment? = nil,
                     uuid: String, labelUuid: String) async throws -> TaskComment {
        guard let token = TodoistKeychain.read() else { throw TodoistError.unauthorized }
        let current = tasks.first { $0.id == task.id } ?? claudeTasks.first { $0.id == task.id } ?? task
        var newLabels: [String]?
        if handOver && !TodoistClient.isForClaude(current.labels) {
            newLabels = current.labels + [TodoistClient.claudeLabel]
        }
        let comment = try await TodoistClient(token: token).addComment(to: task.id, text: text,
                                                                      attachment: attachment, uuid: uuid,
                                                                      labels: newLabels, labelUuid: labelUuid)
        if let newLabels {
            let after = current.relabeled(newLabels)
            tasks.removeAll { $0.id == task.id }
            if !claudeTasks.contains(where: { $0.id == task.id }) { claudeTasks.insert(after, at: 0) }
        }
        if claudeTasks.contains(where: { $0.id == task.id }) {
            noteOwnComment(comment, on: task.id, previousCount: nil)
        }
        if newLabels != nil || claudeTasks.contains(where: { $0.id == task.id }) {
            saveCache(date: updated ?? Date())
        }
        problem = nil
        return comment
    }

    /// Lädt einen Anhang für die Vorschau.
    func download(_ attachment: TaskComment.Attachment) async throws -> URL {
        guard let token = TodoistKeychain.read() else { throw TodoistError.unauthorized }
        return try await TodoistClient(token: token).download(attachment)
    }

    private func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    /// Prüft den Schlüssel bei Todoist und speichert ihn erst dann. Gibt einen Fehlertext zurück oder nil.
    func saveToken(_ raw: String) async -> String? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return "Bitte den Schlüssel einfügen." }
        do {
            try await TodoistClient(token: token).check()
        } catch let error as TodoistError {
            return error == .unauthorized ? "Todoist kennt diesen Schlüssel nicht." : error.text
        } catch {
            return TodoistError.network.text
        }
        guard TodoistKeychain.save(token) else { return "Speichern im Schlüsselbund hat nicht geklappt." }
        hasToken = true
        await reload()
        return nil
    }

    func removeToken() {
        TodoistKeychain.delete()
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
        hasToken = false
        tasks = []
        done = []
        moved = [:]
        projects = []
        claudeTasks = []
        threads = [:]
        results = []
        resultsUpdated = nil
        resultsProblem = nil
        notice = nil
        updated = nil
        problem = nil
        loaded = false
    }
}

extension TodoistError: Equatable {}
