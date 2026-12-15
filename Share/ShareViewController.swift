import SwiftUI
import UIKit
import Security
import UniformTypeIdentifiers

// Build 19, Schritt 2: „Teilen“ aus anderen Apps (PDF aus Mail oder Dateien, Foto aus Fotos) direkt an Claude.
// Legt in Todoist eine Aufgabe mit @für-claude in der Inbox an (Datum heute) und hängt die Datei als Kommentar an.
// Eigener Schlüsselbund-Eintrag: Der Todoist-Schlüssel wird beim ersten Mal hier eingefügt
// (kein geteilter Schlüsselbund und keine App-Gruppe, damit die kostenlose Signatur genügt).

/// Rot für Fehler (Theme.overdue gehört zur App, nicht zur Erweiterung).
private let errorRed = Color(red: 0xC0 / 255, green: 0x4B / 255, blue: 0x3A / 255)

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }
}

/// Schlüssel der Erweiterung (eigener Eintrag, getrennt vom Schlüssel der App).
enum ShareKeychain {
    private static let service = "de.einkaufsliste.einkauf.share.todoist"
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

enum ShareError: Error {
    case unauthorized
    case network
    case tooLarge
    case rejected
    case http(Int)
    case nothingToShare

    var text: String {
        switch self {
        case .unauthorized: return "Todoist-Schlüssel ungültig."
        case .network: return "Keine Verbindung zu Todoist."
        case .tooLarge: return "Die Datei ist zu groß. Todoist (Gratis) nimmt höchstens 5 MB je Anhang."
        case .rejected: return "Todoist hat die Aufgabe abgelehnt."
        case .http(let code): return "Todoist antwortet mit Fehler \(code)."
        case .nothingToShare: return "Hier ist kein Foto und kein PDF dabei."
        }
    }
}

/// Die wenigen Todoist-Aufrufe der Erweiterung (Upload, Aufgabe mit Kommentar anlegen, Schlüssel prüfen).
struct ShareClient {
    let token: String
    private static let base = "https://api.todoist.com/api/v1"
    private static let claudeLabel = "für-claude"

    private struct UploadDTO: Decodable {
        let fileUrl: String?
        let fileName: String?
        let fileSize: Int?
        let fileType: String?
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ShareError.network
        }
        return try Self.checked(data, response)
    }

    private static func checked(_ data: Data, _ response: URLResponse) throws -> Data {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw ShareError.unauthorized }
        if code == 413 { throw ShareError.tooLarge }
        guard (200..<300).contains(code) else { throw ShareError.http(code) }
        return data
    }

    private func authorized(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Prüft den Schlüssel mit einer kleinen Abfrage.
    func check() async throws {
        guard let url = URL(string: Self.base + "/projects?limit=1") else { throw ShareError.network }
        _ = try await send(authorized(url, timeout: 15))
    }

    /// Lädt die Datei hoch (POST /uploads, multipart). Das Ergebnis bleibt am Anhang.
    func upload(_ attachment: PendingAttachment) async throws -> UploadedFile {
        if let done = attachment.uploaded { return done }
        guard attachment.data.count <= AttachmentPrep.limit else { throw ShareError.tooLarge }
        guard let url = URL(string: Self.base + "/uploads") else { throw ShareError.network }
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
        var request = authorized(url, timeout: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.upload(for: request, from: body)
        } catch {
            throw ShareError.network
        }
        let answer = try Self.checked(data, response)
        guard let dto = try? Self.decoder.decode(UploadDTO.self, from: answer),
              let link = dto.fileUrl, !link.isEmpty else { throw ShareError.rejected }
        let file = UploadedFile(url: link,
                                name: dto.fileName ?? attachment.name,
                                size: dto.fileSize ?? attachment.data.count,
                                type: dto.fileType ?? attachment.mime)
        attachment.uploaded = file
        return file
    }

    /// Legt die Aufgabe mit @für-claude an (Inbox, Datum heute) und hängt den Kommentar mit der Datei an.
    /// `uuid` und `noteUuid` bleiben nach einem Netzfehler gleich: Todoist führt den Befehl nur einmal aus.
    func addTask(title: String, comment: String, file: UploadedFile, uuid: String, noteUuid: String) async throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let tempId = "neu-" + uuid
        let args: [String: Any] = ["content": title,
                                   "labels": [Self.claudeLabel],
                                   "due": ["date": formatter.string(from: Date())]]
        let content = comment.isEmpty ? file.name : comment
        let note: [String: Any] = ["item_id": tempId,
                                   "content": content,
                                   "file_attachment": ["file_name": file.name,
                                                       "file_size": file.size,
                                                       "file_type": file.type,
                                                       "file_url": file.url,
                                                       "resource_type": "file"]]
        let commands: [[String: Any]] = [
            ["type": "item_add", "uuid": uuid, "temp_id": tempId, "args": args],
            ["type": "note_add", "uuid": noteUuid, "temp_id": "notiz-" + noteUuid, "args": note]
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: commands),
              let url = URL(string: Self.base + "/sync") else { throw ShareError.rejected }
        var request = authorized(url, timeout: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = String(decoding: json, as: UTF8.self)
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        request.httpBody = Data(("commands=" + encoded).utf8)
        let data = try await send(request)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["sync_status"] as? [String: Any],
              (status[uuid] as? String) == "ok",
              (status[noteUuid] as? String) == "ok" else { throw ShareError.rejected }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    @Published var attachment: PendingAttachment?
    @Published var title = ""
    @Published var comment = ""
    @Published var loading = true
    @Published var busy = false
    @Published var done = false
    @Published var error: String?
    @Published var hasToken: Bool
    @Published var tokenInput = ""

    private let context: NSExtensionContext?
    /// Bleiben nach einem Netzfehler gleich, damit Todoist die Aufgabe nur einmal anlegt.
    private var commandId = UUID().uuidString.lowercased()
    private var noteId = UUID().uuidString.lowercased()

    init(context: NSExtensionContext?) {
        self.context = context
        hasToken = ShareKeychain.read() != nil
    }

    var canSend: Bool {
        hasToken && attachment != nil && !busy && !done
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Holt das erste Foto oder PDF aus dem, was geteilt wird.
    func load() async {
        loading = true
        defer { loading = false }
        let items = (context?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        do {
            for provider in providers {
                if let identifier = Self.identifier(of: provider, conformingTo: .pdf) {
                    let (data, name) = try await Self.fileData(provider, identifier: identifier)
                    guard data.count <= AttachmentPrep.limit else { throw AttachmentError.tooLarge }
                    var fileName = name ?? "Dokument.pdf"
                    if !fileName.lowercased().hasSuffix(".pdf") { fileName += ".pdf" }
                    attachment = PendingAttachment(name: fileName, mime: "application/pdf", data: data, thumbnail: nil)
                    break
                }
                if let identifier = Self.identifier(of: provider, conformingTo: .image) {
                    let (data, _) = try await Self.fileData(provider, identifier: identifier)
                    // Verkleinern im Hintergrund.
                    attachment = try await Task.detached(priority: .userInitiated) {
                        try AttachmentPrep.photo(data: data)
                    }.value
                    break
                }
            }
            if attachment == nil { error = ShareError.nothingToShare.text }
        } catch let failure as AttachmentError {
            error = failure.text
        } catch {
            self.error = AttachmentError.unreadable.text
        }
        if let attachment, title.isEmpty {
            title = Self.suggestedTitle(for: attachment)
        }
    }

    private static func suggestedTitle(for attachment: PendingAttachment) -> String {
        if attachment.isPDF {
            let base = (attachment.name as NSString).deletingPathExtension
            return base.isEmpty ? "Dokument ansehen" : base + " ansehen"
        }
        return "Foto ansehen"
    }

    private static func identifier(of provider: NSItemProvider, conformingTo type: UTType) -> String? {
        provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: type) == true }
    }

    private static func fileData(_ provider: NSItemProvider, identifier: String) async throws -> (Data, String?) {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                // Die Datei ist nur innerhalb dieses Blocks gültig, deshalb hier lesen.
                if let url, let data = try? Data(contentsOf: url), !data.isEmpty {
                    continuation.resume(returning: (data, url.lastPathComponent))
                } else {
                    continuation.resume(throwing: error ?? AttachmentError.unreadable)
                }
            }
        }
    }

    /// Prüft den eingefügten Schlüssel bei Todoist und speichert ihn erst dann.
    func saveToken() async {
        let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !busy else { return }
        busy = true
        error = nil
        do {
            try await ShareClient(token: token).check()
            if ShareKeychain.save(token) {
                hasToken = true
                tokenInput = ""
            } else {
                error = "Der Schlüssel konnte nicht gespeichert werden."
            }
        } catch let failure as ShareError {
            error = failure.text
        } catch {
            self.error = ShareError.network.text
        }
        busy = false
    }

    func pasteToken() {
        if let text = UIPasteboard.general.string { tokenInput = text }
    }

    func removeToken() {
        ShareKeychain.delete()
        hasToken = false
    }

    func send() async {
        guard canSend, let attachment, let token = ShareKeychain.read() else { return }
        busy = true
        error = nil
        let client = ShareClient(token: token)
        do {
            let file = try await client.upload(attachment)
            try await client.addTask(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                     comment: comment.trimmingCharacters(in: .whitespacesAndNewlines),
                                     file: file, uuid: commandId, noteUuid: noteId)
            done = true
            busy = false
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            try? await Task.sleep(nanoseconds: 900_000_000)
            context?.completeRequest(returningItems: nil)
        } catch let failure as ShareError {
            // Nur nach einem Netzfehler dieselben Kennungen behalten (vielleicht kam der Befehl doch an).
            if case .network = failure {} else { newIds() }
            error = failure.text + " Nichts angelegt."
            busy = false
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        } catch {
            self.error = ShareError.network.text + " Nichts angelegt."
            busy = false
        }
    }

    private func newIds() {
        commandId = UUID().uuidString.lowercased()
        noteId = UUID().uuidString.lowercased()
    }

    func cancel() {
        context?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                if model.loading {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Wird vorbereitet …").foregroundStyle(Theme.muted)
                        }
                    }
                }
                if let attachment = model.attachment {
                    Section {
                        chip(attachment)
                    }
                }
                if !model.hasToken {
                    tokenSection
                } else if model.attachment != nil {
                    Section {
                        TextField("Was soll Claude tun?", text: $model.title, axis: .vertical)
                            .font(.system(size: 17))
                            .lineLimit(1...4)
                            .focused($focused)
                            .disabled(model.busy)
                        TextField("Kommentar (optional)", text: $model.comment, axis: .vertical)
                            .font(.system(size: 15))
                            .lineLimit(2...8)
                            .disabled(model.busy)
                    } footer: {
                        Text("Neue Aufgabe in der Inbox, heute, mit @für-claude. Die Datei hängt als Kommentar daran.")
                    }
                }
                if model.busy || model.done || model.error != nil {
                    Section {
                        if model.busy {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Wird gesendet …").foregroundStyle(Theme.muted)
                            }
                        }
                        if model.done {
                            Label("An Claude übergeben", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Theme.green)
                                .fontWeight(.bold)
                        }
                        if let error = model.error {
                            Text(error)
                                .font(.system(size: 14))
                                .foregroundStyle(errorRed)
                        }
                    }
                }
            }
            .navigationTitle("An Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { model.cancel() }
                        .disabled(model.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Senden") { Task { await model.send() } }
                        .fontWeight(.bold)
                        .disabled(!model.canSend)
                }
            }
            .task { await model.load() }
        }
        .tint(Theme.ink)
        .preferredColorScheme(.light)
    }

    private var tokenSection: some View {
        Section {
            SecureField("Todoist-Schlüssel", text: $model.tokenInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(model.busy)
            Button("Aus der Zwischenablage einfügen") { model.pasteToken() }
                .disabled(model.busy)
            Button("Prüfen und speichern") { Task { await model.saveToken() } }
                .fontWeight(.bold)
                .disabled(model.busy || model.tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } header: {
            Text("Einmal einrichten")
        } footer: {
            Text("Der Schlüssel aus Todoist (Einstellungen → Integrationen → Entwickler) wird bei Todoist geprüft und nur in diesem Teilen-Fenster im Schlüsselbund dieses iPhones gespeichert.")
        }
    }

    private func chip(_ item: PendingAttachment) -> some View {
        HStack(spacing: 10) {
            Group {
                if let thumbnail = item.thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.green)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.greenSoft)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}
