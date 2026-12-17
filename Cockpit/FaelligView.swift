import SwiftUI
import UIKit
import QuickLook

extension Theme {
    /// Warmes Rot für „überfällig“ und P1.
    static let overdue = Color(red: 0xC0 / 255, green: 0x4B / 255, blue: 0x3A / 255)
}

/// Welche Aufgabe die Aufgabenansicht zeigt und ob sie aus der Liste „Für Claude“ kommt.
private struct DetailItem: Identifiable {
    let task: DueTask
    let forClaude: Bool
    /// Seit Build 17: Claude hat zuletzt kommentiert (Rückfrage).
    var question: Bool = false
    var id: String { task.id }
}

/// Karte „Fällig“ auf Heute: Todoist heute und überfällig, abhaken mit Rückgängig.
/// Darunter einklappbar „Für Claude“: alle offenen Aufgaben mit @für-claude.
struct FaelligCard: View {
    @ObservedObject var todoist: TodoistModel
    let today: Date
    var openSettings: () -> Void
    /// Seit Build 21: @einkauf-Aufgaben, die nicht übertragen werden konnten, stehen oben in der Karte.
    @ObservedObject private var eingang = EinkaufEingang.shared
    @State private var expanded = false
    @State private var claudeExpanded = false
    @State private var detail: DetailItem?
    @State private var adding = false

    private static let limit = 8

    var body: some View {
        let all = todoist.sorted(today: today)
        let shown = expanded ? all : Array(all.prefix(Self.limit))
        let open = all.filter { !todoist.done.contains($0.id) && todoist.moved[$0.id] == nil }.count

        InfoCard {
            HStack(alignment: .center) {
                CardLabel(text: todoist.hasToken && !all.isEmpty ? "Fällig · Todoist · \(open)" : "Fällig · Todoist")
                Spacer(minLength: 8)
                if todoist.hasToken {
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        adding = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.green)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -12)
                    .padding(.trailing, -8)
                    .accessibilityLabel("Neue Aufgabe")
                }
            }
            if let notice = todoist.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.green)
                    .padding(.top, 6)
                    .transition(.opacity)
            }
            if todoist.hasToken && !eingang.problems.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(eingang.problems) { problem in
                        EinkaufProblemRow(problem: problem) { shop in
                            UISelectionFeedbackGenerator().selectionChanged()
                            Task { await eingang.assign(problem, shop: shop) }
                        }
                    }
                }
                .padding(.top, 8)
            }
            if !todoist.hasToken {
                Text("Todoist ist noch nicht verbunden.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 8)
                Button(action: openSettings) {
                    Text("Schlüssel eingeben")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.green)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if !todoist.loaded {
                Text("Todoist wird geladen …")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 8)
            } else if all.isEmpty && todoist.problem == nil {
                Text("Heute nichts fällig.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 8)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { task in
                        TaskRow(task: task,
                                today: today,
                                done: todoist.done.contains(task.id),
                                movedTo: todoist.moved[task.id]?.day,
                                comments: task.noteCount,
                                toggle: { toggle(task) },
                                undoMove: { undoMove(task) },
                                open: { detail = DetailItem(task: task, forClaude: false) })
                    }
                    if all.count > Self.limit {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                        } label: {
                            Text(expanded ? "Weniger zeigen" : "+ \(all.count - Self.limit) weitere")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.green)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)
            }
            if todoist.hasToken && todoist.loaded && !todoist.claudeQueue(today: today).isEmpty {
                claudeSection
            }
            if todoist.hasToken, let problem = todoist.problem {
                Text(problemText(problem))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.overdue)
                    .padding(.top, 6)
            }
        }
        .sheet(item: $detail) { item in
            // Seit Build 21: Verschieben auch in der Liste „Für Claude“.
            // Bei Rückfragen bleibt es aus.
            TaskDetailView(task: item.task, today: today, todoist: todoist, allowMove: !item.question,
                           question: item.question)
        }
        .sheet(isPresented: $adding) {
            NewTaskView(todoist: todoist, today: today)
        }
        .animation(.easeInOut(duration: 0.2), value: todoist.notice)
    }

    /// „Für Claude · N“: eingeklappt eine Zeile, aufgeklappt die Aufgaben (neueste oben).
    private var claudeSection: some View {
        // Seit Build 21 ohne Dauerbrenner: keine wiederkehrenden, keine mit Datum nach morgen.
        let list = todoist.claudeQueue(today: today)
        let listed = Set(list.map { $0.id })
        let open = list.filter { !todoist.done.contains($0.id) }.count
        let asking = todoist.questions.filter { listed.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.top, 6)
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(.easeInOut(duration: 0.2)) { claudeExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "paperplane")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 26, alignment: .leading)
                    Text("Für Claude · \(open)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    if asking > 0 {
                        Text(asking == 1 ? "· 1 Rückfrage" : "· \(asking) Rückfragen")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.green)
                    }
                    Spacer()
                    Image(systemName: claudeExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.muted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(claudeExpanded ? "Für Claude zuklappen" : "Für Claude aufklappen")
            if claudeExpanded {
                ForEach(list) { task in
                    let question = todoist.question(for: task.id)
                    TaskRow(task: task,
                            today: today,
                            done: todoist.done.contains(task.id),
                            comments: task.noteCount,
                            subtitle: question.map(questionSubtitle) ?? claudeSubtitle(task),
                            accent: question != nil,
                            toggle: { toggle(task) },
                            open: {
                                if let question { todoist.markSeen(question) }
                                detail = DetailItem(task: task, forClaude: true, question: question != nil)
                            })
                }
            }
        }
    }

    /// Seit Build 17: „Rückfrage · heute, 09:48“.
    private func questionSubtitle(_ question: ClaudeQuestion) -> String {
        guard let posted = question.thread.lastPosted else { return "Rückfrage" }
        return "Rückfrage · " + claudeWhen(posted)
    }

    /// „ohne Datum“, „heute“, „seit Mo, 7.12.“ oder „Mi, 16.12.“, dazu ggf. die Uhrzeit.
    private func claudeSubtitle(_ task: DueTask) -> String {
        if task.isUndated { return "ohne Datum" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        var text: String
        if task.day == today {
            text = "heute"
        } else {
            formatter.dateFormat = "EE, d.M."
            text = (task.overdue(today: today) ? "seit " : "") + formatter.string(from: task.day)
        }
        if let time = task.time {
            formatter.dateFormat = "HH:mm"
            text += ", " + formatter.string(from: time)
        }
        return text
    }

    private func problemText(_ problem: String) -> String {
        guard let updated = todoist.updated, !todoist.tasks.isEmpty else { return problem }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = Calendar.current.isDateInToday(updated) ? "HH:mm" : "d.M. HH:mm"
        return "\(problem) Stand: \(formatter.string(from: updated))"
    }

    private func undoMove(_ task: DueTask) {
        UISelectionFeedbackGenerator().selectionChanged()
        Task { await todoist.undoMove(task) }
    }

    private func toggle(_ task: DueTask) {
        if todoist.done.contains(task.id) {
            UISelectionFeedbackGenerator().selectionChanged()
            Task { await todoist.undo(task) }
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            Task { await todoist.complete(task) }
        }
    }
}

/// Kreisfarbe nach Priorität, wie in Todoist.
private func priorityColor(_ priority: Int) -> Color {
    switch priority {
    case 4: return Theme.overdue
    case 3: return Color(red: 0xE0 / 255, green: 0x8A / 255, blue: 0x1E / 255)
    case 2: return Color(red: 0x3A / 255, green: 0x6F / 255, blue: 0xC4 / 255)
    default: return Theme.faded
    }
}

/// Zweite Zeile: „gestern“, „seit Mo, 7.12.“ oder Uhrzeit; dazu „wiederkehrend“.
private func dueText(_ task: DueTask, today: Date) -> String? {
    var parts: [String] = []
    let calendar = Calendar.current
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    if task.overdue(today: today) {
        let days = calendar.dateComponents([.day], from: task.day, to: today).day ?? 0
        if days == 1 {
            parts.append("gestern")
        } else {
            formatter.dateFormat = "EE, d.M."
            parts.append("seit " + formatter.string(from: task.day))
        }
    }
    if let time = task.time {
        formatter.dateFormat = "HH:mm"
        parts.append(formatter.string(from: time))
    }
    if task.recurring { parts.append("wiederkehrend") }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

/// „Mo, 14.12.“ bzw. „morgen“ für verschobene Aufgaben.
private func shortDay(_ day: Date, today: Date) -> String {
    let calendar = Calendar.current
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), calendar.isDate(day, inSameDayAs: tomorrow) {
        return "morgen"
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.dateFormat = "EE, d.M."
    return formatter.string(from: day)
}

/// Eine Zeile: Kreis zum Abhaken, Titel, darunter fällig seit / Uhrzeit, rechts das Projekt.
/// Verschoben: blass, „verschoben auf …“ und „Rückgängig“ bis zum nächsten Laden.
struct TaskRow: View {
    let task: DueTask
    let today: Date
    let done: Bool
    var movedTo: Date? = nil
    /// Seit Build 21: Zahl der Kommentare (rechts klein mit Sprechblase), nil oder 0 = nichts.
    var comments: Int? = nil
    /// Eigene zweite Zeile (Liste „Für Claude“); sonst „gestern“ / Uhrzeit wie bei „Fällig“.
    var subtitle: String? = nil
    /// Seit Build 17: zweite Zeile grün mit Sprechblase (Rückfrage von Claude).
    var accent: Bool = false
    var toggle: () -> Void
    var undoMove: () -> Void = {}
    var open: () -> Void

    var body: some View {
        if let movedTo {
            movedBody(movedTo)
        } else {
            normalBody
        }
    }

    private func movedBody(_ day: Date) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "arrow.right.circle")
                .font(.system(size: 20))
                .foregroundStyle(Theme.faded)
                .frame(width: 34, height: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.faded)
                    .lineLimit(2)
                Text("verschoben auf " + shortDay(day, today: today))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Rückgängig", action: undoMove)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.green)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
    }

    private var normalBody: some View {
        HStack(alignment: .center, spacing: 6) {
            Button(action: toggle) {
                ZStack {
                    if done {
                        Circle().fill(Theme.green).frame(width: 22, height: 22)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .strokeBorder(priorityColor(task.priority), lineWidth: 2)
                            .frame(width: 22, height: 22)
                    }
                }
                .frame(width: 34, height: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(done ? "Abgehakt, rückgängig machen" : "Abhaken")

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.system(size: 15))
                        .strikethrough(done)
                        .foregroundStyle(done ? Theme.faded : Theme.ink)
                        .lineLimit(2)
                    if !done, accent, let sub = subtitle {
                        HStack(spacing: 4) {
                            Image(systemName: "bubble.left.fill")
                                .font(.system(size: 10))
                            Text(sub)
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Theme.green)
                    } else if !done, let sub = subtitle ?? dueText(task, today: today) {
                        Text(sub)
                            .font(.system(size: 12, weight: task.overdue(today: today) ? .semibold : .regular))
                            .foregroundStyle(task.overdue(today: today) ? Theme.overdue : Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if done {
                    Button("Rückgängig", action: toggle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.green)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                } else if !task.project.isEmpty || (comments ?? 0) > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        if !task.project.isEmpty {
                            Text(task.project)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                        if let count = comments, count > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "bubble.left")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("\(count)")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(Theme.muted)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(count == 1 ? "1 Kommentar" : "\(count) Kommentare")
                        }
                    }
                    .frame(maxWidth: 110, alignment: .trailing)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { if !done { open() } }
        }
        .frame(minHeight: 44)
    }
}

/// Ansicht einer Aufgabe in der App, damit Todoist nicht geöffnet werden muss.
struct TaskDetailView: View {
    let task: DueTask
    let today: Date
    @ObservedObject var todoist: TodoistModel
    /// false in der Liste „Für Claude“: dort gibt es kein Verschieben.
    var allowMove: Bool = true
    /// Seit Build 16: erledigte Aufgabe aus „Von Claude“. Dann kein Verschieben, kein Erledigt,
    /// und der Kommentar geht mit „Zurück an Claude“ (Aufgabe wieder offen mit @für-claude).
    var result: ClaudeResult? = nil
    /// Seit Build 17: offene @für-claude-Aufgabe mit Rückfrage von Claude. Antworten = Kommentar schreiben,
    /// die Aufgabe bleibt offen bei Claude.
    var question: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var busy = false
    @State private var moveError: String?

    // Kommentare
    @FocusState private var commentFocused: Bool
    @State private var comments: [TaskComment] = []
    @State private var commentsLoaded = false
    @State private var commentsError: String?
    @State private var draft = ""
    /// Seit Build 19: Foto oder PDF zum Kommentar (höchstens eins).
    @State private var attachment: PendingAttachment?
    @State private var handOver = false
    @State private var sending = false
    @State private var sendError: String?
    @State private var handedOver = false
    /// Bleiben nach einem Netzfehler gleich, damit Todoist den Kommentar nur einmal anlegt.
    @State private var commentId = UUID().uuidString.lowercased()
    @State private var labelId = UUID().uuidString.lowercased()
    @State private var confirmDiscard = false

    // Anhänge
    @State private var preview: URL?
    @State private var opening: String?
    @State private var openError: String?

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Es gibt etwas zu senden: Text oder Anhang.
    private var hasContent: Bool { !trimmedDraft.isEmpty || attachment != nil }
    private var isWithClaude: Bool { handedOver || TodoistClient.isForClaude(task.labels) }

    private func day(plus days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: today) ?? today
    }

    /// Uhrzeit der Aufgabe (Stunde, Minute), falls sie eine hat – sie bleibt beim Verschieben.
    private var keptTime: DateComponents? {
        task.time.map { Calendar.current.dateComponents([.hour, .minute], from: $0) }
    }

    private func move(to target: Date, time: DateComponents?) {
        guard !busy else { return }
        busy = true
        moveError = nil
        Task {
            let error = await todoist.move(task, to: target, time: time)
            busy = false
            if let error {
                moveError = error
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
    }

    private func moveButton(_ title: String, target: Date) -> some View {
        Button {
            move(to: target, time: keptTime)
        } label: {
            LabeledContent {
                Text(dayLabel(target))
                    .foregroundStyle(Theme.muted)
            } label: {
                Text(title).foregroundStyle(Theme.ink)
            }
        }
        .disabled(busy)
    }

    private func dayLabel(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EE, d.M."
        return formatter.string(from: day)
    }

    private var dueLine: String {
        if task.isUndated { return "ohne Datum" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EEEE, d. MMMM"
        var text = formatter.string(from: task.day)
        if let time = task.time {
            formatter.dateFormat = "HH:mm"
            text += ", " + formatter.string(from: time)
        }
        if task.recurring { text += " · wiederkehrend" }
        return text
    }

    private var shownLabels: [String] {
        var labels = task.labels
        if handedOver && !TodoistClient.isForClaude(labels) { labels.append(TodoistClient.claudeLabel) }
        return labels
    }

    // MARK: Kommentare

    private func loadComments() async {
        do {
            comments = try await todoist.comments(for: task)
            commentsError = nil
            // Seit Build 17: Stand für die Rückfragen gleich übernehmen (z. B. Antwort in der Todoist-App).
            if result == nil { todoist.updateThread(task.id, comments: comments) }
        } catch {
            commentsError = "Kommentare nicht geladen. " + ((error as? TodoistError)?.text ?? TodoistError.network.text)
        }
        commentsLoaded = true
    }

    private func send() {
        let text = trimmedDraft
        guard !sending, hasContent else { return }
        sending = true
        sendError = nil
        commentFocused = false
        let sentAttachment = attachment
        if let result {
            sendBack(text, attachment: sentAttachment, result: result)
            return
        }
        let wantsHandOver = handOver && !isWithClaude
        Task {
            do {
                let comment = try await todoist.sendComment(text, to: task, handOver: wantsHandOver,
                                                            attachment: sentAttachment,
                                                            uuid: commentId, labelUuid: labelId)
                comments.append(comment)
                if wantsHandOver { handedOver = true }
                finishSend()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch let failure as TodoistError where failure == .labelFailed {
                // Der Kommentar ist angekommen, nur das Etikett nicht.
                finishSend()
                sendError = failure.text
                await loadComments()
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            } catch let failure as TodoistError {
                // Nur nach einem Netzfehler dieselben Kennungen behalten (vielleicht kam der Befehl doch an).
                if failure != .network { newIds() }
                sendError = failure.text + " Nichts gesendet."
                sending = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } catch {
                sendError = TodoistError.network.text + " Nichts gesendet."
                sending = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    /// „Zurück an Claude“. Schließt die Ansicht, sobald die Aufgabe wieder offen ist.
    private func sendBack(_ text: String, attachment sentAttachment: PendingAttachment?, result: ClaudeResult) {
        Task {
            do {
                try await todoist.sendBack(text, for: result, attachment: sentAttachment,
                                           reopenUuid: labelId, noteUuid: commentId)
                finishSend()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            } catch let failure as TodoistError where failure == .commentMissing {
                // Wieder offen, aber ohne Kommentar: Text bleibt stehen, ein zweiter Versuch hängt ihn an.
                newIds()
                sending = false
                sendError = failure.text
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            } catch let failure as TodoistError where failure == .reopenFailed {
                // Der Kommentar ist angekommen: Text nicht doppelt senden.
                finishSend()
                sendError = failure.text
                await loadComments()
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            } catch let failure as TodoistError {
                if failure != .network { newIds() }
                sendError = failure.text + " Nichts gesendet."
                sending = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } catch {
                sendError = TodoistError.network.text + " Nichts gesendet."
                sending = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func finishSend() {
        draft = ""
        attachment = nil
        handOver = false
        sending = false
        newIds()
    }

    private func newIds() {
        commentId = UUID().uuidString.lowercased()
        labelId = UUID().uuidString.lowercased()
    }

    private func open(_ attachment: TaskComment.Attachment, of comment: TaskComment) {
        guard attachment.isFile else {
            openURL(attachment.url)
            return
        }
        guard opening == nil else { return }
        opening = comment.id
        openError = nil
        Task {
            do {
                preview = try await todoist.download(attachment)
            } catch {
                openError = "Anhang nicht geladen. " + ((error as? TodoistError)?.text ?? TodoistError.network.text)
            }
            opening = nil
        }
    }

    private func stamp(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            formatter.dateFormat = "'heute,' HH:mm"
        } else if calendar.isDateInYesterday(date) {
            formatter.dateFormat = "'gestern,' HH:mm"
        } else if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            formatter.dateFormat = "EE, d.M., HH:mm"
        } else {
            formatter.dateFormat = "d.M.yyyy, HH:mm"
        }
        return formatter.string(from: date)
    }

    /// Kommentartext mit Markdown (fett, Links), sonst schlicht.
    private func rendered(_ text: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attributed)
        }
        return Text(text)
    }

    private func commentRow(_ comment: TaskComment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !comment.text.isEmpty {
                rendered(comment.text)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
            }
            if let attachment = comment.attachment {
                Button {
                    open(attachment, of: comment)
                } label: {
                    HStack(spacing: 6) {
                        if opening == comment.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: attachment.isPDF ? "doc.richtext"
                                  : (attachment.isFile ? "paperclip" : "link"))
                        }
                        Text(attachment.name)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.green)
                    .frame(minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(opening != nil)
                .accessibilityLabel("Anhang öffnen: \(attachment.name)")
            }
            if let when = stamp(comment.posted) {
                Text(when)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var commentsSection: some View {
        Section {
            if !commentsLoaded && comments.isEmpty {
                HStack {
                    ProgressView()
                    Text("Kommentare werden geladen …").foregroundStyle(Theme.muted)
                }
            } else if comments.isEmpty && commentsError == nil {
                Text("Noch keine Kommentare.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
            }
            ForEach(comments) { comment in
                commentRow(comment)
            }
            if let commentsError {
                Text(commentsError)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.overdue)
            }
            if let openError {
                Text(openError)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.overdue)
            }
            TextField(result != nil ? "Rückfrage an Claude" : (question ? "Antwort an Claude" : "Kommentar schreiben"),
                      text: $draft, axis: .vertical)
                .font(.system(size: 15))
                .lineLimit(2...8)
                .focused($commentFocused)
                .disabled(sending)
            AttachControl(attachment: $attachment, disabled: sending)
            if !isWithClaude && result == nil {
                Toggle(isOn: $handOver) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("An Claude übergeben").foregroundStyle(Theme.ink)
                        Text("setzt @für-claude").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
                .tint(Theme.green)
                .disabled(sending)
            }
            Button(action: send) {
                HStack {
                    if sending {
                        ProgressView()
                        Text("Wird gesendet …").foregroundStyle(Theme.muted)
                    } else if result != nil {
                        Label("Zurück an Claude", systemImage: "arrow.uturn.backward.circle.fill")
                            .fontWeight(.bold)
                            .foregroundStyle(hasContent ? Theme.green : Theme.faded)
                    } else {
                        Label("Senden", systemImage: "arrow.up.circle.fill")
                            .fontWeight(.bold)
                            .foregroundStyle(hasContent ? Theme.green : Theme.faded)
                    }
                }
            }
            .disabled(sending || !hasContent)
            if let sendError {
                Text(sendError)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.overdue)
            }
        } header: {
            Text(comments.isEmpty ? "Kommentare" : "Kommentare · \(comments.count)")
        } footer: {
            if result != nil {
                Text("Öffnet die Aufgabe wieder mit @für-claude und hängt deinen Kommentar an. Sie steht dann unter „Für Claude“.")
            } else if question {
                Text("Claude wartet auf deine Antwort. Die Aufgabe bleibt offen bei Claude (@für-claude); die Rückfrage verschwindet, sobald deine Antwort der letzte Kommentar ist. Diktieren: Mikrofon auf der Tastatur.")
            } else if isWithClaude {
                Text("Bei Claude (@für-claude). Diktieren: Mikrofon auf der Tastatur.")
            } else if handOver {
                Text("Die Aufgabe geht an den Heim-PC-Claude und erscheint dann unter „Für Claude“ statt unter „Fällig“.")
            } else {
                Text("Diktieren: Mikrofon auf der Tastatur.")
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(task.title)
                        .font(.system(size: 19, weight: .bold))
                    if !task.note.isEmpty {
                        Text(task.note)
                            .font(.system(size: 15))
                            .textSelection(.enabled)
                    }
                }
                Section("Details") {
                    if let result {
                        LabeledContent("Erledigt") {
                            Text(stamp(result.completed) ?? "")
                                .foregroundStyle(Theme.muted)
                        }
                    } else {
                        LabeledContent("Fällig") {
                            Text(dueLine)
                                .foregroundStyle(task.overdue(today: today) ? Theme.overdue : Theme.muted)
                        }
                    }
                    if !task.project.isEmpty {
                        LabeledContent("Projekt", value: task.project)
                    }
                    LabeledContent("Priorität", value: "P\(5 - min(max(task.priority, 1), 4))")
                    if !shownLabels.isEmpty {
                        LabeledContent("Etiketten", value: shownLabels.map { "@" + $0 }.joined(separator: " "))
                    }
                }
                commentsSection
                if allowMove && !handedOver && result == nil {
                    Section {
                        if task.overdue(today: today) {
                            moveButton("Heute", target: today)
                        }
                        moveButton("Morgen", target: day(plus: 1))
                        moveButton("Nächste Woche", target: day(plus: 7))
                        NavigationLink {
                            MoveDatePicker(task: task, today: today, busy: busy) { target, time in
                                move(to: target, time: time)
                            }
                        } label: {
                            Text("Datum wählen").foregroundStyle(Theme.ink)
                        }
                        .disabled(busy)
                        if busy {
                            HStack {
                                ProgressView()
                                Text("Wird verschoben …").foregroundStyle(Theme.muted)
                            }
                        }
                        if let moveError {
                            Text(moveError)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.overdue)
                        }
                    } header: {
                        Text("Verschieben")
                    } footer: {
                        if task.recurring {
                            Text("Wiederkehrend: Verschoben wird nur dieses Mal, die Wiederholung bleibt.")
                        } else if task.time != nil {
                            Text("Die Uhrzeit bleibt erhalten.")
                        }
                    }
                }
                // Seit Build 21: „Abschließen“ bei allem, was mit Claude zu tun hat (Rückfrage, Von Claude,
                // Für Claude): hakt ab (falls noch offen), merkt „von Daniel abgeschlossen“ und blendet die
                // Aufgabe überall aus, auch unter „Von Claude“. Sonst wie bisher „Erledigt“.
                Section {
                    Button {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        if let result {
                            todoist.finish(result)
                        } else if isWithClaude || question {
                            Task { await todoist.finish(task) }
                        } else {
                            Task { await todoist.complete(task) }
                        }
                        dismiss()
                    } label: {
                        Label(result != nil || isWithClaude || question ? "Abschließen" : "Erledigt",
                              systemImage: "checkmark.circle")
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.green)
                    }
                    .disabled(sending)
                } footer: {
                    if result != nil {
                        Text("Die Aufgabe ist schon erledigt. Abschließen nimmt sie aus „Von Claude“ und dem Verlauf.")
                    } else if isWithClaude || question {
                        Text("Hakt die Aufgabe in Todoist ab. Sie erscheint danach nirgends mehr, auch nicht unter „Von Claude“.")
                    }
                }
            }
            .navigationTitle(result != nil ? "Von Claude" : (question ? "Rückfrage" : "Aufgabe"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        if !hasContent && !sending {
                            dismiss()
                        } else {
                            confirmDiscard = true
                        }
                    }
                    .fontWeight(.bold)
                }
            }
            .confirmationDialog("Der Kommentar ist noch nicht gesendet.", isPresented: $confirmDiscard,
                                titleVisibility: .visible) {
                Button("Verwerfen", role: .destructive) { dismiss() }
                Button("Weiter schreiben", role: .cancel) {}
            }
            .task {
                await loadComments()
            }
            .quickLookPreview($preview)
        }
        .tint(Theme.ink)
        .preferredColorScheme(.light)
        // Kein versehentliches Wegwischen, wenn ein Kommentar angefangen ist.
        .interactiveDismissDisabled(sending || hasContent)
    }
}

/// „Datum wählen“: Kalender, Uhrzeit an/aus (vorbelegt mit der bisherigen), dann verschieben.
struct MoveDatePicker: View {
    let task: DueTask
    let today: Date
    let busy: Bool
    var move: (Date, DateComponents?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var withTime: Bool
    @State private var clock: Date

    init(task: DueTask, today: Date, busy: Bool, move: @escaping (Date, DateComponents?) -> Void) {
        self.task = task
        self.today = today
        self.busy = busy
        self.move = move
        let start = max(task.day, today)
        _date = State(initialValue: Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start)
        _withTime = State(initialValue: task.time != nil)
        let nine = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: today) ?? today
        _clock = State(initialValue: task.time ?? nine)
    }

    private var label: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EE, d.M."
        var text = formatter.string(from: date)
        if withTime {
            formatter.dateFormat = "HH:mm"
            text += ", " + formatter.string(from: clock)
        }
        return text
    }

    var body: some View {
        List {
            Section {
                DatePicker("Tag", selection: $date, in: today..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Locale(identifier: "de_DE"))
            }
            Section {
                Toggle("Mit Uhrzeit", isOn: $withTime)
                if withTime {
                    DatePicker("Uhrzeit", selection: $clock, displayedComponents: .hourAndMinute)
                        .environment(\.locale, Locale(identifier: "de_DE"))
                }
            }
            Section {
                Button {
                    let time = withTime ? Calendar.current.dateComponents([.hour, .minute], from: clock) : nil
                    dismiss()
                    move(Calendar.current.startOfDay(for: date), time)
                } label: {
                    Text("Verschieben auf \(label)")
                        .fontWeight(.bold)
                        .foregroundStyle(Theme.green)
                }
                .disabled(busy)
            } footer: {
                if task.recurring {
                    Text("Nur dieses Mal. Die Wiederholung bleibt.")
                }
            }
        }
        .navigationTitle("Datum wählen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Einstellungen hinter dem Zahnrad: Todoist-Schlüssel und Kalender-Auswahl.
struct SettingsView: View {
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var todoist: TodoistModel
    @Environment(\.dismiss) private var dismiss
    @State private var tokenInput = ""
    @State private var checking = false
    @State private var tokenError: String?
    @State private var confirmRemove = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if todoist.hasToken {
                        LabeledContent("Status") {
                            Label("Verbunden", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Theme.green)
                        }
                        Button("Schlüssel entfernen", role: .destructive) { confirmRemove = true }
                    } else {
                        SecureField("API-Schlüssel einfügen", text: $tokenInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 15, design: .monospaced))
                        Button {
                            Task {
                                checking = true
                                tokenError = await todoist.saveToken(tokenInput)
                                checking = false
                                if tokenError == nil { tokenInput = "" }
                            }
                        } label: {
                            HStack {
                                Text("Prüfen und speichern").fontWeight(.bold)
                                if checking {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(checking || tokenInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        if let tokenError {
                            Text(tokenError)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.overdue)
                        }
                    }
                } header: {
                    Text("Todoist")
                } footer: {
                    Text(todoist.hasToken
                         ? "Der Schlüssel liegt nur im Schlüsselbund dieses iPhones. „Fällig“ zeigt heute und überfällig, ohne die Etiketten @anstehend und @für-claude."
                         : "Einmalig nötig. Den Schlüssel findest du in Todoist unter Einstellungen → Integrationen → Entwickler → API-Token. Er wird nur im Schlüsselbund dieses iPhones gespeichert.")
                }

                Section {
                    Text(WidgetBridge.statusText)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                } header: {
                    Text("Widget")
                }

                Section("Kalender") {
                    if calendar.access == .granted {
                        NavigationLink("Kalender auswählen") {
                            CalendarChoicesList(calendar: calendar)
                        }
                    } else {
                        Text("Kein Zugriff auf den Kalender. Einstellungen → Cockpit → Kalender → Vollzugriff.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .fontWeight(.bold)
                }
            }
            .confirmationDialog("Todoist-Schlüssel entfernen?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Entfernen", role: .destructive) { todoist.removeToken() }
            } message: {
                Text("„Fällig“ bleibt dann leer, bis du wieder einen Schlüssel eingibst.")
            }
        }
        .tint(Theme.ink)
        .preferredColorScheme(.light)
    }
}

/// Datum beim Anlegen: vorgewählt „Heute“.
private enum NewDue: Equatable {
    case today, tomorrow, nextWeek, none, custom
}

/// „Neue Aufgabe“: Titel (diktierbar über die Tastatur), Beschreibung (einklappbar),
/// Datum, Projekt (vorgewählt Inbox), Schalter „Für Claude“ (@für-claude).
/// Schließt nach dem Anlegen. Ohne Netz bleibt alles stehen; ein zweiter Versuch legt nichts doppelt an.
struct NewTaskView: View {
    @ObservedObject var todoist: TodoistModel
    let today: Date
    @Environment(\.dismiss) private var dismiss

    private enum Field { case title, note, comment }
    @FocusState private var focus: Field?

    @State private var title = ""
    @State private var note = ""
    @State private var showNote = false
    @State private var comment = ""
    @State private var showComment = false
    @State private var due: NewDue = .today
    @State private var customDay: Date
    @State private var customTime: DateComponents?
    @State private var projectId: String?
    @State private var forClaude = false
    @State private var busy = false
    @State private var error: String?
    /// Bleibt nach einem Netzfehler gleich, damit Todoist den Befehl nur einmal ausführt.
    @State private var commandId = UUID().uuidString.lowercased()
    @State private var noteCommandId = UUID().uuidString.lowercased()

    init(todoist: TodoistModel, today: Date) {
        self.todoist = todoist
        self.today = today
        _customDay = State(initialValue: Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today)
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func day(plus days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: today) ?? today
    }

    private func dayLabel(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EE, d.M."
        return formatter.string(from: day)
    }

    private var customLabel: String {
        var text = dayLabel(customDay)
        if let customTime {
            text += String(format: ", %02d:%02d", customTime.hour ?? 0, customTime.minute ?? 0)
        }
        return text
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

    /// Andere Projekte als die Inbox, eingerückt wie in Todoist.
    private var otherProjects: [TodoistProject] { todoist.projects.filter { !$0.inbox } }

    private func dueRow(_ title: String, _ value: NewDue, detail: String? = nil) -> some View {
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
        .disabled(busy)
    }

    private func save() {
        guard !busy, !trimmedTitle.isEmpty else { return }
        busy = true
        error = nil
        focus = nil
        let draft = NewTaskDraft(title: trimmedTitle,
                                 note: showNote ? note : "",
                                 day: chosenDay,
                                 time: due == .custom ? customTime : nil,
                                 projectId: projectId,
                                 forClaude: forClaude,
                                 comment: showComment ? comment : "")
        Task {
            do {
                try await todoist.create(draft, uuid: commandId, noteUuid: noteCommandId)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                busy = false
                dismiss()
            } catch let failure as TodoistError {
                // Nur nach einem Netzfehler dieselbe Kennung behalten (vielleicht kam der Befehl doch an).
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

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Was ist zu tun?", text: $title, axis: .vertical)
                        .font(.system(size: 17))
                        .lineLimit(1...4)
                        .focused($focus, equals: .title)
                        .submitLabel(.done)
                        .onChange(of: title) { _, text in
                            // Zeilenumbruch (Taste „Fertig“) heißt: anlegen.
                            if text.contains("\n") {
                                title = text.replacingOccurrences(of: "\n", with: " ")
                                save()
                            }
                        }
                        .disabled(busy)
                    if showNote {
                        TextField("Beschreibung", text: $note, axis: .vertical)
                            .font(.system(size: 15))
                            .lineLimit(3...10)
                            .focused($focus, equals: .note)
                            .disabled(busy)
                    } else {
                        Button {
                            showNote = true
                            focus = .note
                        } label: {
                            Label("Beschreibung hinzufügen", systemImage: "text.alignleft")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.green)
                        }
                        .disabled(busy)
                    }
                    if showComment {
                        TextField("Kommentar", text: $comment, axis: .vertical)
                            .font(.system(size: 15))
                            .lineLimit(2...10)
                            .focused($focus, equals: .comment)
                            .disabled(busy)
                    } else {
                        Button {
                            showComment = true
                            focus = .comment
                        } label: {
                            Label("Kommentar hinzufügen", systemImage: "text.bubble")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.green)
                        }
                        .disabled(busy)
                    }
                } footer: {
                    Text(showComment
                         ? "Der Kommentar erscheint in Todoist unter der Aufgabe. Diktieren: Mikrofon auf der Tastatur."
                         : "Diktieren: Mikrofon auf der Tastatur.")
                }

                if busy || error != nil {
                    Section {
                        if busy {
                            HStack {
                                ProgressView()
                                Text("Wird angelegt …").foregroundStyle(Theme.muted)
                            }
                        }
                        if let error {
                            Text(error)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.overdue)
                        }
                    }
                }

                Section("Datum") {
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
                                Text(customLabel).foregroundStyle(Theme.muted)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Theme.green)
                            }
                        }
                    }
                    .disabled(busy)
                }

                Section {
                    Picker("Projekt", selection: $projectId) {
                        Text("Inbox").tag(String?.none)
                        ForEach(otherProjects) { project in
                            Text(String(repeating: "    ", count: project.depth) + project.name)
                                .tag(Optional(project.id))
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .disabled(busy)
                    Toggle(isOn: $forClaude) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Für Claude").foregroundStyle(Theme.ink)
                            Text("@für-claude").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                    }
                    .tint(Theme.green)
                    .disabled(busy)
                } footer: {
                    if forClaude {
                        Text("Der Heim-PC-Claude arbeitet die Aufgabe ab. Sie erscheint nicht unter „Fällig“.")
                    } else if due != .today {
                        Text("„Fällig“ zeigt nur heute und überfällig. Die Aufgabe steht in Todoist und erscheint dort an ihrem Tag.")
                    }
                }
            }
            .navigationTitle("Neue Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anlegen", action: save)
                        .fontWeight(.bold)
                        .disabled(busy || trimmedTitle.isEmpty)
                }
            }
            .task {
                await todoist.loadProjectsIfNeeded()
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focus = .title }
            }
        }
        .tint(Theme.ink)
        .preferredColorScheme(.light)
        // Kein versehentliches Wegwischen, wenn schon etwas eingetippt oder diktiert ist.
        .interactiveDismissDisabled(busy || !trimmedTitle.isEmpty || !note.isEmpty || !comment.isEmpty)
    }
}

/// „Datum wählen“ beim Anlegen: Kalender ab heute, Schalter „Mit Uhrzeit“ (vorbelegt 9:00).
struct NewTaskDatePicker: View {
    let today: Date
    @Binding var day: Date
    @Binding var time: DateComponents?
    var choose: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pickedDay: Date
    @State private var withTime: Bool
    @State private var clock: Date

    init(today: Date, day: Binding<Date>, time: Binding<DateComponents?>, choose: @escaping () -> Void) {
        self.today = today
        _day = day
        _time = time
        self.choose = choose
        _pickedDay = State(initialValue: max(day.wrappedValue, today))
        _withTime = State(initialValue: time.wrappedValue != nil)
        let calendar = Calendar.current
        let start = time.wrappedValue ?? DateComponents(hour: 9, minute: 0)
        _clock = State(initialValue: calendar.date(bySettingHour: start.hour ?? 9, minute: start.minute ?? 0,
                                                   second: 0, of: today) ?? today)
    }

    private var label: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EE, d.M."
        var text = formatter.string(from: pickedDay)
        if withTime {
            formatter.dateFormat = "HH:mm"
            text += ", " + formatter.string(from: clock)
        }
        return text
    }

    var body: some View {
        List {
            Section {
                DatePicker("Tag", selection: $pickedDay, in: today..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Locale(identifier: "de_DE"))
            }
            Section {
                Toggle("Mit Uhrzeit", isOn: $withTime)
                    .tint(Theme.green)
                if withTime {
                    DatePicker("Uhrzeit", selection: $clock, displayedComponents: .hourAndMinute)
                        .environment(\.locale, Locale(identifier: "de_DE"))
                }
            }
            Section {
                Button {
                    day = Calendar.current.startOfDay(for: pickedDay)
                    time = withTime ? Calendar.current.dateComponents([.hour, .minute], from: clock) : nil
                    choose()
                    dismiss()
                } label: {
                    Text("Übernehmen: \(label)")
                        .fontWeight(.bold)
                        .foregroundStyle(Theme.green)
                }
            }
        }
        .navigationTitle("Datum wählen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Seit Build 21: eine @einkauf-Aufgabe, die nicht (ganz) in die Einkaufsliste übertragen wurde.
/// Hell orange oben in der Karte „Fällig“; bei unbekanntem oder zurückgenommenem Laden mit Laden-Chips.
struct EinkaufProblemRow: View {
    let problem: EinkaufEingang.Problem
    var choose: (String) -> Void

    private static let fill = Color(red: 0xFF / 255, green: 0xF7 / 255, blue: 0xEC / 255)
    private static let border = Color(red: 0xE7 / 255, green: 0xC9 / 255, blue: 0xA6 / 255)
    private static let text = Color(red: 0x8A / 255, green: 0x4B / 255, blue: 0x08 / 255)

    private var heading: String {
        switch problem.kind {
        case .unknownShop: return "Einkauf · Laden unbekannt"
        case .failed: return "Einkauf · nicht eingetragen"
        case .undone: return "Einkauf · zurückgenommen"
        }
    }

    private var detail: String? {
        switch problem.kind {
        case .unknownShop(let raw):
            return raw.isEmpty ? "In welche Liste?" : "„\(raw)“ kennt das Cockpit nicht. In welche Liste?"
        case .failed(let reason, let done, let total):
            let part = total > 0 && done > 0 ? " \(done) von \(total) eingetragen." : ""
            return reason + "." + part + " Nächster Versuch beim nächsten Laden."
        case .undone:
            return "Wird nicht von selbst eingetragen. Erneut eintragen in:"
        }
    }

    private var showsChips: Bool {
        switch problem.kind {
        case .unknownShop, .undone: return true
        case .failed: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "cart")
                    .font(.system(size: 12, weight: .semibold))
                Text(heading)
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(Self.text)
            Text(problem.task.title)
                .font(.system(size: 15))
                .foregroundStyle(Theme.ink)
                .lineLimit(3)
            if let detail {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }
            if showsChips {
                HStack(spacing: 6) {
                    ForEach(ReminderStore.shopNames, id: \.self) { shop in
                        Button {
                            choose(shop)
                        } label: {
                            Text(shop)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 44)
                                .background(Color.white, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("In die Liste \(shop) eintragen")
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Self.border, lineWidth: 1))
    }
}
