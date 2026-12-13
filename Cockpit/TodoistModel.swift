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

    func overdue(today: Date) -> Bool { day < today }

    /// Dieselbe Aufgabe mit neuem Tag (und ggf. neuer Uhrzeit).
    func moved(day: Date, time: Date?, raw: String) -> DueTask {
        var copy = DueTask(id: id, title: title, note: note, project: project, labels: labels,
                           priority: priority, day: day, time: time, recurring: recurring, order: order)
        copy.dueRaw = raw
        copy.dueString = dueString
        copy.dueLang = dueLang
        copy.dueTimezone = dueTimezone
        return copy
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

    var text: String {
        switch self {
        case .unauthorized: return "Todoist-Schlüssel ungültig. Zahnrad → Todoist."
        case .http(let code): return "Todoist antwortet mit Fehler \(code)."
        case .network: return "Keine Verbindung zu Todoist."
        case .rejected: return "Todoist hat die Änderung abgelehnt."
        case .recurrenceLost: return "Die Wiederholung wäre verloren gegangen. Nichts verschoben."
        }
    }
}

/// Die Teile der Todoist-Schnittstelle (API v1), die das Cockpit braucht.
struct TodoistClient {
    let token: String
    private static let base = "https://api.todoist.com/api/v1"
    /// Diese Etiketten erscheinen nicht unter „Fällig“.
    static let hiddenLabels: Set<String> = ["anstehend", "für-claude"]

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

        struct Due: Decodable {
            let date: String
            let datetime: String?
            let isRecurring: Bool?
            let string: String?
            let lang: String?
            let timezone: String?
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

    /// Heute und überfällig, ohne die verborgenen Etiketten; dazu alle Projekte.
    func dueTasks() async throws -> (tasks: [DueTask], projects: [TodoistProject]) {
        async let tasksCall: [TaskDTO] = all("/tasks/filter",
                                             query: "query=" + Self.encode("today | overdue") + "&lang=en&limit=200")
        async let projectsCall: [ProjectDTO] = all("/projects", query: "limit=200")
        let (tasks, projects) = try await (tasksCall, projectsCall)

        let ordered = Self.ordered(projects)
        var names: [String: String] = [:]
        for project in ordered { names[project.id] = project.name }

        let list: [DueTask] = tasks.compactMap { dto in
            guard let task = Self.makeTask(dto, names: names), !Self.isHidden(task) else { return nil }
            return task
        }
        return (list, ordered)
    }

    /// Nur die Projekte (für „Neue Aufgabe“, falls noch keine geladen sind).
    func projects() async throws -> [TodoistProject] {
        Self.ordered(try await all("/projects", query: "limit=200"))
    }

    static func isHidden(_ task: DueTask) -> Bool {
        let hidden = Set(hiddenLabels.map(normalized))
        return task.labels.contains { hidden.contains(normalized($0)) }
    }

    /// Aufgabe aus Todoist in die Form für „Fällig“. nil ohne Datum.
    private static func makeTask(_ dto: TaskDTO, names: [String: String]) -> DueTask? {
        guard let due = dto.due, let parsed = parseDue(due.datetime ?? due.date) else { return nil }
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
        return task
    }

    /// Legt eine Aufgabe über die Sync-Schnittstelle an (item_add).
    /// `uuid` bleibt bei einem Wiederholungsversuch gleich: Todoist führt denselben Befehl nur einmal aus,
    /// so entsteht nach einem Netzfehler keine doppelte Aufgabe.
    /// Gibt die neue Aufgabe zurück, wenn sie ein Datum hat und sich nachlesen lässt.
    func add(_ draft: NewTaskDraft, raw: String?, uuid: String, names: [String: String]) async throws -> DueTask? {
        let tempId = "neu-" + uuid
        var args: [String: Any] = ["content": draft.title]
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { args["description"] = note }
        if let project = draft.projectId { args["project_id"] = project }
        if draft.forClaude { args["labels"] = ["für-claude"] }
        if let raw { args["due"] = ["date": raw] }
        let command: [String: Any] = ["type": "item_add", "uuid": uuid, "temp_id": tempId, "args": args]
        let json = try JSONSerialization.data(withJSONObject: [command])
        let form = "commands=" + Self.encode(String(decoding: json, as: UTF8.self))
        let data = try await request("/sync", method: "POST", form: form)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["sync_status"] as? [String: Any],
              (status[uuid] as? String) == "ok" else { throw TodoistError.rejected }
        guard raw != nil,
              let mapping = object["temp_id_mapping"] as? [String: Any],
              let id = mapping[tempId] as? String,
              let fresh = try? await request("/tasks/\(Self.encode(id))"),
              let dto = try? Self.decoder.decode(TaskDTO.self, from: fresh) else { return nil }
        return Self.makeTask(dto, names: names)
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
    /// Kurze Bestätigung nach „Neue Aufgabe“, z. B. „Angelegt für Mo, 14.12. · Inbox“.
    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?

    private static let cacheKey = "todoist.faellig.cache"
    private var loading = false

    private struct Cache: Codable {
        let tasks: [DueTask]
        let date: Date
        /// Optional, damit der gespeicherte Stand aus Build 12/13 lesbar bleibt.
        var projects: [TodoistProject]? = nil
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            tasks = cache.tasks
            updated = cache.date
            projects = cache.projects ?? []
            loaded = true
        }
    }

    private func saveCache(date: Date) {
        if let data = try? JSONEncoder().encode(Cache(tasks: tasks, date: date, projects: projects)) {
            UserDefaults.standard.set(data, forKey: Self.cacheKey)
        }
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
        do {
            let fresh = try await TodoistClient(token: token).dueTasks()
            tasks = fresh.tasks
            projects = fresh.projects
            done = []
            moved = [:]
            updated = Date()
            problem = nil
            loaded = true
            saveCache(date: Date())
        } catch let error as TodoistError {
            problem = error.text
            loaded = true
        } catch {
            problem = TodoistError.network.text
            loaded = true
        }
    }

    func complete(_ task: DueTask) async {
        guard let token = TodoistKeychain.read(), !done.contains(task.id) else { return }
        done.insert(task.id)
        do {
            try await TodoistClient(token: token).close(task.id)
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
        let after = task.moved(day: start, time: moment, raw: raw)
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = after }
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
    func create(_ draft: NewTaskDraft, uuid: String) async throws {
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
        let created = try await TodoistClient(token: token).add(draft, raw: raw, uuid: uuid, names: names)

        let today = calendar.startOfDay(for: Date())
        if let created, created.day <= today, !TodoistClient.isHidden(created),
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
        showNotice(draft.forClaude ? "An Claude übergeben · \(project)" : "Angelegt \(when) · \(project)")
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
        notice = nil
        updated = nil
        problem = nil
        loaded = false
    }
}

extension TodoistError: Equatable {}
