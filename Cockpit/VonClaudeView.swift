import SwiftUI
import UIKit

/// Karte „Von Claude“ auf Heute (Build 16): erledigte @für-claude-Aufgaben der letzten 7 Tage
/// mit dem letzten Kommentar als Rückmeldung. Neu ist, was auf diesem iPhone noch nicht angetippt wurde.
/// Erscheint nur, wenn es etwas gibt.
struct VonClaudeCard: View {
    @ObservedObject var todoist: TodoistModel
    let today: Date
    @State private var expanded = false
    @State private var detail: ClaudeResult?

    private static let limit = 8

    var body: some View {
        if todoist.hasToken && !todoist.results.isEmpty {
            card
        }
    }

    private var card: some View {
        let all = todoist.results
        let shown = expanded ? all : Array(all.prefix(Self.limit))
        let fresh = todoist.newResultCount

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
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { result in
                    ResultRow(result: result, isNew: todoist.isNew(result), today: today) {
                        UISelectionFeedbackGenerator().selectionChanged()
                        todoist.markSeen(result)
                        detail = result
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
            .padding(.top, 4)
            if let problem = todoist.resultsProblem {
                Text(problemText(problem))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.overdue)
                    .padding(.top, 6)
            }
        }
        .sheet(item: $detail) { result in
            TaskDetailView(task: result.task, today: today, todoist: todoist, allowMove: false, result: result)
        }
    }

    private func problemText(_ problem: String) -> String {
        guard let updated = todoist.resultsUpdated else { return problem }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = Calendar.current.isDateInToday(updated) ? "HH:mm" : "d.M. HH:mm"
        return "\(problem) Stand: \(formatter.string(from: updated))"
    }
}

/// Eine Rückmeldung: grüner Punkt, wenn neu; Titel; letzter Kommentar auf zwei Zeilen;
/// rechts Erledigungszeit und Projekt.
private struct ResultRow: View {
    let result: ClaudeResult
    let isNew: Bool
    let today: Date
    var open: () -> Void

    private var when: String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        if calendar.isDateInToday(result.completed) {
            formatter.dateFormat = "'heute,' HH:mm"
        } else if calendar.isDateInYesterday(result.completed) {
            formatter.dateFormat = "'gestern,' HH:mm"
        } else {
            formatter.dateFormat = "EE, d.M."
        }
        return formatter.string(from: result.completed)
    }

    /// Kommentar als schlichter Text: Markdown wie **fett** und Links ohne Zeichen.
    private var commentText: String? {
        guard let text = result.lastComment else { return nil }
        let plain = (try? AttributedString(markdown: text,
                                          options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? text
        return plain.replacingOccurrences(of: "\n", with: " ")
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 6) {
                Circle()
                    .fill(isNew ? Theme.green : Color.clear)
                    .frame(width: 8, height: 8)
                    .padding(.top, 7)
                    .frame(width: 14, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.task.title)
                        .font(.system(size: 15, weight: isNew ? .semibold : .regular))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if let comment = commentText {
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
                    Text(when)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                    if !result.task.project.isEmpty {
                        Text(result.task.project)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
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
        .accessibilityHint(isNew ? "Neu. Öffnet die Rückmeldung" : "Öffnet die Rückmeldung")
    }
}
