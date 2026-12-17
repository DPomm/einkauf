import SwiftUI
import UIKit

/// „heute, 09:48“, „gestern, 22:55“ oder „Do, 10.12.“ (Karte „Von Claude“, Liste „Für Claude“).
func claudeWhen(_ date: Date) -> String {
    let calendar = Calendar.current
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    if calendar.isDateInToday(date) {
        formatter.dateFormat = "'heute,' HH:mm"
    } else if calendar.isDateInYesterday(date) {
        formatter.dateFormat = "'gestern,' HH:mm"
    } else {
        formatter.dateFormat = "EE, d.M."
    }
    return formatter.string(from: date)
}

/// Karte „Von Claude“ auf Heute.
/// Build 16: erledigte @für-claude-Aufgaben der letzten 7 Tage mit dem letzten Kommentar als Rückmeldung.
/// Build 17: darüber der Abschnitt „Rückfrage“ – offene @für-claude-Aufgaben, deren letzter Kommentar
/// mit „Claude:“ beginnt. Neu ist, was auf diesem iPhone noch nicht angetippt wurde.
/// Erscheint nur, wenn es etwas gibt.
struct VonClaudeCard: View {
    @ObservedObject var todoist: TodoistModel
    let today: Date
    @State private var expanded = false
    @State private var detail: Detail?
    /// Seit Build 21: alle Rückmeldungen der letzten 7 Tage, auch die schon gelesenen.
    @State private var showingHistory = false

    private static let limit = 8

    /// Was die Aufgabenansicht zeigt: eine Rückmeldung (erledigt) oder eine Rückfrage (offen).
    private enum Detail: Identifiable {
        case result(ClaudeResult)
        case question(ClaudeQuestion)

        var id: String {
            switch self {
            case .result(let result): return "r" + result.id
            case .question(let question): return "q" + question.id
            }
        }
    }

    var body: some View {
        if todoist.hasToken && (!todoist.results.isEmpty || !todoist.questions.isEmpty) {
            card
        }
    }

    private var card: some View {
        let questions = todoist.questions
        // Seit Build 21 nur Ungelesenes; eine geöffnete Rückmeldung verschwindet, der Verlauf bleibt erreichbar.
        let all = todoist.unreadResults
        let history = todoist.results
        let shown = expanded ? all : Array(all.prefix(Self.limit))
        let fresh = todoist.newResultCount + todoist.newQuestionCount

        return InfoCard {
            HStack(spacing: 6) {
                CardLabel(text: "Von Claude")
                if fresh > 0 {
                    Text("· \(fresh) neu".uppercased())
                        .font(.system(size: 12, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.green)
                }
            }
            if !questions.isEmpty {
                subLabel(questions.count == 1 ? "Rückfrage" : "Rückfragen · \(questions.count)",
                         icon: "bubble.left.fill", color: Theme.green)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(questions) { question in
                        ClaudeRow(title: question.task.title,
                                  comment: question.thread.lastText.map(ClaudeText.line),
                                  when: question.thread.lastPosted.map(claudeWhen),
                                  project: question.task.project,
                                  comments: question.thread.count,
                                  isNew: todoist.isNew(question),
                                  hint: "Rückfrage von Claude") {
                            UISelectionFeedbackGenerator().selectionChanged()
                            todoist.markSeen(question)
                            detail = .question(question)
                        }
                    }
                }
            }
            if !all.isEmpty {
                if !questions.isEmpty {
                    Divider().padding(.top, 6)
                    subLabel("Erledigt · neu", icon: "checkmark.circle", color: Theme.muted)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { result in
                        ClaudeRow(title: result.task.title,
                                  comment: result.lastComment.map(ClaudeText.line),
                                  when: claudeWhen(result.completed),
                                  project: result.task.project,
                                  comments: result.commentCount,
                                  isNew: todoist.isNew(result),
                                  hint: "Rückmeldung") {
                            UISelectionFeedbackGenerator().selectionChanged()
                            todoist.markSeen(result)
                            detail = .result(result)
                        }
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
                .padding(.top, questions.isEmpty ? 4 : 0)
            }
            if !history.isEmpty {
                if !questions.isEmpty || !all.isEmpty { Divider().padding(.top, 6) }
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    showingHistory = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 22, alignment: .leading)
                        Text("Verlauf · 7 Tage · \(history.count)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.faded)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Verlauf der Rückmeldungen, \(history.count)")
            }
            if let problem = todoist.resultsProblem {
                Text(problemText(problem))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.overdue)
                    .padding(.top, 6)
            }
        }
        .sheet(item: $detail) { item in
            switch item {
            case .result(let result):
                TaskDetailView(task: result.task, today: today, todoist: todoist, allowMove: false, result: result)
            case .question(let question):
                TaskDetailView(task: question.task, today: today, todoist: todoist, allowMove: false,
                               question: true)
            }
        }
        .sheet(isPresented: $showingHistory) {
            ClaudeHistoryView(todoist: todoist, today: today)
        }
    }

    private func subLabel(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 13, weight: .bold))
        }
        .foregroundStyle(color)
        .padding(.top, 8)
    }

    private func problemText(_ problem: String) -> String {
        guard let updated = todoist.resultsUpdated else { return problem }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = Calendar.current.isDateInToday(updated) ? "HH:mm" : "d.M. HH:mm"
        return "\(problem) Stand: \(formatter.string(from: updated))"
    }
}

/// Eine Zeile der Karte: grüner Punkt, wenn neu; Titel; letzter Kommentar auf zwei Zeilen
/// (ohne „Claude:“); rechts Zeit und Projekt.
private struct ClaudeRow: View {
    let title: String
    let comment: String?
    let when: String?
    let project: String
    /// Seit Build 21: Zahl der Kommentare (kleine Sprechblase), 0 = nichts.
    var comments: Int = 0
    let isNew: Bool
    let hint: String
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 6) {
                Circle()
                    .fill(isNew ? Theme.green : Color.clear)
                    .frame(width: 8, height: 8)
                    .padding(.top, 7)
                    .frame(width: 14, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: isNew ? .semibold : .regular))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if let comment {
                        Text(comment)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    } else {
                        Text("Keine Rückmeldung")
                            .font(.system(size: 13).italic())
                            .foregroundStyle(Theme.faded)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    if let when {
                        Text(when)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                    if !project.isEmpty {
                        Text(project)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                    if comments > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "bubble.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("\(comments)")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Theme.muted)
                        .accessibilityLabel(comments == 1 ? "1 Kommentar" : "\(comments) Kommentare")
                    }
                }
                .frame(maxWidth: 110, alignment: .trailing)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isNew ? "Neu. \(hint) öffnen" : "\(hint) öffnen")
    }
}

/// Seit Build 21: Verlauf aller Rückmeldungen der letzten 7 Tage (auch gelesene), neueste oben.
/// Mit „Abschließen“ in der Aufgabenansicht verschwindet eine Rückmeldung auch hier.
struct ClaudeHistoryView: View {
    @ObservedObject var todoist: TodoistModel
    let today: Date
    @Environment(\.dismiss) private var dismiss
    @State private var detail: ClaudeResult?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if todoist.results.isEmpty {
                        Text("In den letzten 7 Tagen keine Rückmeldungen.")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.muted)
                            .padding(.top, 8)
                    }
                    ForEach(todoist.results) { result in
                        ClaudeRow(title: result.task.title,
                                  comment: result.lastComment.map(ClaudeText.line),
                                  when: claudeWhen(result.completed),
                                  project: result.task.project,
                                  comments: result.commentCount,
                                  isNew: todoist.isNew(result),
                                  hint: "Rückmeldung") {
                            UISelectionFeedbackGenerator().selectionChanged()
                            todoist.markSeen(result)
                            detail = result
                        }
                        Divider()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .background(Theme.background)
            .navigationTitle("Verlauf · Von Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .fontWeight(.bold)
                }
            }
            .sheet(item: $detail) { result in
                TaskDetailView(task: result.task, today: today, todoist: todoist, allowMove: false, result: result)
            }
        }
        .tint(Theme.ink)
        .preferredColorScheme(.light)
    }
}
