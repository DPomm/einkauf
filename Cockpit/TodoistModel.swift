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

    func overdue(today: Date) -> Bool { day < today }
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

    var text: String {
        switch self {
        case .unauthorized: return "Todoist-Schlüssel ungültig. Zahnrad → Todoist."
        case .http(let code): return "Todoist antwortet mit Fehler \(code)."
        case .network: return "Keine Verbindung zu Todoist."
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
        }
    }

    private struct ProjectDTO: Decodable {
        let id: String
        let name: String
        let inboxProject: Bool?
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func request(_ path: String, query: String? = nil, method: String = "GET") async throws -> Data {
        var text = Self.base + path
        if let query { text += "?" + query }
        guard let url = URL(string: text) else { throw TodoistError.network }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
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

    /// Heute und überfällig, ohne die verborgenen Etiketten.
    func dueTasks() async throws -> [DueTask] {
        async let tasksCall: [TaskDTO] = all("/tasks/filter",
                                             query: "query=" + Self.encode("today | overdue") + "&lang=en&limit=200")
        async let projectsCall: [ProjectDTO] = all("/projects", query: "limit=200")
        let (tasks, projects) = try await (tasksCall, projectsCall)

        var names: [String: String] = [:]
        for project in projects {
            names[project.id] = project.inboxProject == true ? "Inbox" : project.name
        }
        let hidden = Set(Self.hiddenLabels.map(Self.normalized))

        return tasks.compactMap { dto in
            guard let due = dto.due,
                  let parsed = Self.parseDue(due.datetime ?? due.date) else { return nil }
            let labels = dto.labels ?? []
            if labels.contains(where: { hidden.contains(Self.normalized($0)) }) { return nil }
            return DueTask(id: dto.id,
                           title: dto.content,
                           note: dto.description ?? "",
                           project: dto.projectId.flatMap { names[$0] } ?? "",
                           labels: labels,
                           priority: dto.priority ?? 1,
                           day: parsed.day,
                           time: parsed.time,
                           recurring: due.isRecurring ?? false,
                           order: dto.childOrder ?? 0)
        }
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

    private static let cacheKey = "todoist.faellig.cache"
    private var loading = false

    private struct Cache: Codable {
        let tasks: [DueTask]
        let date: Date
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            tasks = cache.tasks
            updated = cache.date
            loaded = true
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
            tasks = fresh
            done = []
            updated = Date()
            problem = nil
            loaded = true
            if let data = try? JSONEncoder().encode(Cache(tasks: fresh, date: Date())) {
                UserDefaults.standard.set(data, forKey: Self.cacheKey)
            }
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
        updated = nil
        problem = nil
        loaded = false
    }
}

extension TodoistError: Equatable {}
