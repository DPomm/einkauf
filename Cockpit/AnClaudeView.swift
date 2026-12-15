import SwiftUI
import UIKit

/// Ziel des Plus-Knopfs in der Tab-Leiste (seit Build 18).
enum QuickTarget: Hashable {
    case claude, me, einkauf
}

/// Datum im Fenster „An Claude“. Vorgewählt: heute.
private enum QuickDue: Equatable {
    case today, tomorrow, nextWeek, none, custom
}

/// Teilt einen Auftrag in Titel und Kommentar.
/// Titel: erste Zeile, sonst der erste Satz (Diktat liefert keine Zeilenumbrüche), höchstens 80 Zeichen.
/// Ist der Text länger als der Titel, geht er vollständig als Kommentar mit.
enum QuickText {
    static let maxTitle = 80

    static func split(_ raw: String) -> (title: String, comment: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ("", "") }
        var title = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? text
        // Erster Satz: bis zum ersten „. “, „? “ oder „! “.
        // Zu kurze „Sätze“ (z. B. „z. B.“, „Nr. 3“) zählen nicht.
        var searchStart = title.startIndex
        while let range = title.range(of: #"[.?!](\s|$)"#, options: .regularExpression,
                                      range: searchStart..<title.endIndex) {
            if title.distance(from: title.startIndex, to: range.lowerBound) >= 12 {
                let mark = title[range].first
                title = String(title[..<range.lowerBound])
                if let mark, mark == "?" || mark == "!" { title.append(mark) }
                break
            }
            searchStart = range.upperBound
        }
        title = title.trimmingCharacters(in: .whitespaces)
        if title.count > maxTitle {
            let cut = title.prefix(maxTitle)
            if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > 30 {
                title = String(cut[..<space]) + " …"
            } else {
                title = String(cut) + "…"
            }
        }
        if title.isEmpty { title = String(text.prefix(maxTitle)) }
        // Nur Titel (ggf. mit Schlusspunkt) → kein Kommentar.
        let bare = text.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        let comment = (bare == title || text == title) ? "" : text
        return (title, comment)
    }
}

/// Fenster hinter dem Plus-Knopf: Auftrag an Claude, Aufgabe für mich oder Artikel für den Einkauf.
/// Tastatur sofort offen (Diktat über das Mikrofon der Tastatur). Schließt nach dem Senden und meldet
/// den Bestätigungstext über `done`.
struct AnClaudeView: View {
    @ObservedObject var todoist: TodoistModel
    @ObservedObject var shopping: ShoppingController
    var done: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @FocusState private var focused: Bool
    @State private var target: QuickTarget = .claude
    @State private var text = ""
    /// Seit Build 19: Foto oder PDF, das als Kommentar an die Aufgabe geht (nicht beim Einkauf).
    @State private var attachment: PendingAttachment?
    @State private var shop: String
    @State private var due: QuickDue = .today
    @State private var customDay: Date
    @State private var customTime: DateComponents?
    @State private var projectId: String?
    @State private var busy = false
    @State private var error: String?
    /// Bleibt nach einem Netzfehler gleich, damit Todoist den Befehl nur einmal ausführt.
    @State private var commandId = UUID().uuidString.lowercased()
    @State private var noteCommandId = UUID().uuidString.lowercased()

    private let today = Calendar.current.startOfDay(for: Date())

    init(todoist: TodoistModel, shopping: ShoppingController, done: @escaping (String) -> Void) {
        self.todoist = todoist
        self.shopping = shopping
        self.done = done
        _shop = State(initialValue: shopping.selectedShop)
        let start = Calendar.current.startOfDay(for: Date())
        _customDay = State(initialValue: Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Läden: die Listen, die es in Erinnerungen gibt, sonst die festen Namen.
    private var shops: [String] { shopping.shops.isEmpty ? ReminderStore.shopNames : shopping.shops }

    /// Artikel wie im Einkauf: durch Komma getrennt.
    private var items: [String] {
        trimmed.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var screenTitle: String {
        switch target {
        case .claude: return "An Claude"
        case .me: return "Neue Aufgabe"
        case .einkauf: return "Einkauf"
        }
    }

    private var actionTitle: String {
        switch target {
        case .claude: return "Senden"
        case .me: return "Anlegen"
        case .einkauf: return "Eintragen"
        }
    }

    private var placeholder: String {
        switch target {
        case .claude: return "Was soll Claude tun?"
        case .me: return "Was ist zu tun?"
        case .einkauf: return "Brot, 10 Erbsen, Butter"
        }
    }

    private func day(plus days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: today) ?? today
    }

    private func dayLabel(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EE, d.M."
        return formatter.string(from: day)
    }

    private var dueLabel: String {
        switch due {
        case .today: return "Heute"
        case .tomorrow: return "Morgen"
        case .nextWeek: return dayLabel(day(plus: 7))
        case .none: return "Ohne Datum"
        case .custom:
            var label = dayLabel(customDay)
            if let customTime {
                label += String(format: ", %02d:%02d", customTime.hour ?? 0, customTime.minute ?? 0)
            }
            return label
        }
    }

    private var chosenDay: Date? {
        switch due {
        case .today: return today
        case .tomorrow: return day(plus: 1)
        case .nextWeek: return day(plus: 7)
        case .none: return nil
        case .custom: return customDay
        }
    }

    private var projectName: String {
        projectId.flatMap { id in todoist.projects.first { $0.id == id }?.name } ?? "Inbox"
    }

    private var otherProjects: [TodoistProject] { todoist.projects.filter { !$0.inbox } }

    private var canSend: Bool {
        guard !busy, !trimmed.isEmpty else { return false }
        if target == .einkauf { return !items.isEmpty }
        return todoist.hasToken
    }

    // MARK: Senden

    private func send() {
        guard canSend else { return }
        error = nil
        if target == .einkauf {
            sendShopping()
        } else {
            sendTask()
        }
    }

    private func sendShopping() {
        busy = true
        let list = shop
        let count = items.count
        Task {
            shopping.errorMessage = nil
            let added = await shopping.add(text: trimmed, to: list)
            busy = false
            if added > 0 {
                var message = added == 1 ? "1 Artikel → \(list)" : "\(added) Artikel → \(list)"
                if added < count { message += " · \(count - added) fehlen" }
                done(message)
                dismiss()
            } else {
                error = shopping.errorMessage ?? "Eintragen in „\(list)“ hat nicht geklappt."
                shopping.errorMessage = nil
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func sendTask() {
        busy = true
        focused = false
        let parts = QuickText.split(text)
        let draft = NewTaskDraft(title: parts.title,
                                 note: "",
                                 day: chosenDay,
                                 time: due == .custom ? customTime : nil,
                                 projectId: projectId,
                                 forClaude: target == .claude,
                                 comment: parts.comment,
                                 attachment: attachment)
        Task {
            do {
                let message = try await todoist.create(draft, uuid: commandId, noteUuid: noteCommandId,
                                                       announce: false)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                busy = false
                done(message)
                dismiss()
            } catch let failure as TodoistError {
                if failure != .network {
                    commandId = UUID().uuidString.lowercased()
                    noteCommandId = UUID().uuidString.lowercased()
                }
                error = failure.text + " Nichts angelegt."
                busy = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } catch {
                self.error = TodoistError.network.text + " Nichts angelegt."
                busy = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    // MARK: Ansicht

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Ziel", selection: $target) {
                        Text("Claude").tag(QuickTarget.claude)
                        Text("Ich").tag(QuickTarget.me)
                        Text("Einkauf").tag(QuickTarget.einkauf)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .disabled(busy)
                }

                if target == .einkauf {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(shops, id: \.self) { name in
                                    shopChip(name)
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }

                Section {
                    TextField(placeholder, text: $text, axis: .vertical)
                        .font(.system(size: 17))
                        .lineLimit(target == .einkauf ? 2...6 : 4...12)
                        .focused($focused)
                        .disabled(busy)
                    if !trimmed.isEmpty {
                        preview
                    }
                    if target != .einkauf {
                        AttachControl(attachment: $attachment, disabled: busy)
                    }
                } footer: {
                    Text(footer)
                }

                if busy || error != nil {
                    Section {
                        if busy {
                            HStack {
                                ProgressView()
                                Text(target == .einkauf ? "Wird eingetragen …" : "Wird gesendet …")
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        if let error {
                            Text(error)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.overdue)
                        }
                    }
                }

                if target != .einkauf {
                    if todoist.hasToken {
                        Section {
                            NavigationLink {
                                dueChooser
                            } label: {
                                HStack {
                                    Text("Datum").foregroundStyle(Theme.ink)
                                    Spacer()
                                    Text(dueLabel).foregroundStyle(Theme.muted)
                                }
                            }
                            .disabled(busy)
                            Picker("Projekt", selection: $projectId) {
                                Text("Inbox").tag(String?.none)
                                ForEach(otherProjects) { project in
                                    Text(String(repeating: "    ", count: project.depth) + project.name)
                                        .tag(Optional(project.id))
                                }
                            }
                            .pickerStyle(.navigationLink)
                            .disabled(busy)
                        }
                    } else {
                        Section {
                            Text("Todoist ist noch nicht verbunden. Schlüssel unter Heute → Zahnrad eingeben.")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.overdue)
                        }
                    }
                }
            }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(actionTitle, action: send)
                        .fontWeight(.bold)
                        .disabled(!canSend)
                }
            }
            .task {
                await todoist.loadProjectsIfNeeded()
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
            }
            .onChange(of: target) { _, _ in
                UISelectionFeedbackGenerator().selectionChanged()
                error = nil
            }
        }
        .tint(Theme.ink)
        .preferredColorScheme(.light)
        // Kein versehentliches Wegwischen, wenn schon etwas eingetippt oder diktiert ist.
        .interactiveDismissDisabled(busy || !trimmed.isEmpty || attachment != nil)
    }

    private var footer: String {
        switch target {
        case .claude:
            return "Mit @für-claude. Steht danach unter „Für Claude“. Diktieren: Mikrofon auf der Tastatur."
        case .me:
            return due == .today
                ? "Erscheint unter „Fällig“. Diktieren: Mikrofon auf der Tastatur."
                : "Steht in Todoist und erscheint an ihrem Tag. Diktieren: Mikrofon auf der Tastatur."
        case .einkauf:
            return "Mehrere Artikel mit Komma. Direkt in die Erinnerungen-Liste, ohne Todoist."
        }
    }

    /// „Titel: …“ unter dem Feld, beim Einkauf „3 Artikel → Rewe: …“.
    @ViewBuilder private var preview: some View {
        if target == .einkauf {
            let names = items.map { part -> String in
                let parsed = ItemText.parse(part)
                if let quantity = parsed.quantity { return "\(quantity) × \(parsed.name)" }
                return parsed.name
            }
            (Text(names.count == 1 ? "1 Artikel → \(shop): " : "\(names.count) Artikel → \(shop): ").bold()
                .foregroundColor(Theme.ink)
             + Text(names.joined(separator: " · ")))
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
        } else {
            let parts = QuickText.split(text)
            VStack(alignment: .leading, spacing: 2) {
                (Text("Titel: ").bold().foregroundColor(Theme.ink) + Text(parts.title))
                if !parts.comment.isEmpty {
                    Text("Ganzer Text geht als Kommentar an die Aufgabe.")
                }
                if attachment != nil {
                    Text(parts.comment.isEmpty ? "Der Anhang geht als Kommentar an die Aufgabe."
                                               : "Der Anhang geht mit dem Kommentar an die Aufgabe.")
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.muted)
        }
    }

    private func shopChip(_ name: String) -> some View {
        let selected = shop == name
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            shop = name
        } label: {
            Text(name)
                .font(.system(size: 14, weight: selected ? .bold : .semibold))
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(selected ? Theme.ink : Color.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dueChooser: some View {
        List {
            Section {
                dueRow("Heute", .today, detail: dayLabel(today))
                dueRow("Morgen", .tomorrow, detail: dayLabel(day(plus: 1)))
                dueRow("Nächste Woche", .nextWeek, detail: dayLabel(day(plus: 7)))
                dueRow("Ohne Datum", .none)
                NavigationLink {
                    NewTaskDatePicker(today: today, day: $customDay, time: $customTime) {
                        due = .custom
                    }
                } label: {
                    HStack {
                        Text("Datum wählen").foregroundStyle(Theme.ink)
                        Spacer()
                        if due == .custom {
                            Text(dueLabel).foregroundStyle(Theme.muted)
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.green)
                        }
                    }
                }
            }
        }
        .navigationTitle("Datum")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func dueRow(_ title: String, _ value: QuickDue, detail: String? = nil) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            due = value
        } label: {
            HStack {
                Text(title).foregroundStyle(Theme.ink)
                Spacer()
                if let detail {
                    Text(detail).foregroundStyle(Theme.muted)
                }
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.green)
                    .opacity(due == value ? 1 : 0)
                    .frame(width: 20)
            }
            .contentShape(Rectangle())
        }
    }
}
