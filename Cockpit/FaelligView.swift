import SwiftUI
import UIKit

extension Theme {
    /// Warmes Rot für „überfällig“ und P1.
    static let overdue = Color(red: 0xC0 / 255, green: 0x4B / 255, blue: 0x3A / 255)
}

/// Karte „Fällig“ auf Heute: Todoist heute und überfällig, abhaken mit Rückgängig.
struct FaelligCard: View {
    @ObservedObject var todoist: TodoistModel
    let today: Date
    var openSettings: () -> Void
    @State private var expanded = false
    @State private var detail: DueTask?

    private static let limit = 8

    var body: some View {
        let all = todoist.sorted(today: today)
        let shown = expanded ? all : Array(all.prefix(Self.limit))
        let open = all.filter { !todoist.done.contains($0.id) && todoist.moved[$0.id] == nil }.count

        InfoCard {
            CardLabel(text: todoist.hasToken && !all.isEmpty ? "Fällig · Todoist · \(open)" : "Fällig · Todoist")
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
                                toggle: { toggle(task) },
                                undoMove: { undoMove(task) },
                                open: { detail = task })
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
            if todoist.hasToken, let problem = todoist.problem {
                Text(problemText(problem))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.overdue)
                    .padding(.top, 6)
            }
        }
        .sheet(item: $detail) { task in
            TaskDetailView(task: task, today: today, todoist: todoist)
        }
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
                    if !done, let sub = dueText(task, today: today) {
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
                } else if !task.project.isEmpty {
                    Text(task.project)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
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
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var moveError: String?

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
                    LabeledContent("Fällig") {
                        Text(dueLine)
                            .foregroundStyle(task.overdue(today: today) ? Theme.overdue : Theme.muted)
                    }
                    if !task.project.isEmpty {
                        LabeledContent("Projekt", value: task.project)
                    }
                    LabeledContent("Priorität", value: "P\(5 - min(max(task.priority, 1), 4))")
                    if !task.labels.isEmpty {
                        LabeledContent("Etiketten", value: task.labels.map { "@" + $0 }.joined(separator: " "))
                    }
                }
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
                Section {
                    Button {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        Task { await todoist.complete(task) }
                        dismiss()
                    } label: {
                        Label("Erledigt", systemImage: "checkmark.circle")
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.green)
                    }
                }
            }
            .navigationTitle("Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .fontWeight(.bold)
                }
            }
        }
        .tint(Theme.ink)
        .preferredColorScheme(.light)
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
