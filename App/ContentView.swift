import Combine
import EventKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: ShoppingController
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(ReminderStore.listName)
                .refreshable { await controller.reload() }
                .safeAreaInset(edge: .bottom) { bottomBar }
        }
        .task { await controller.setup() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await controller.reload() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            Task { await controller.reload() }
        }
        .alert("Hinweis", isPresented: Binding(
            get: { controller.errorMessage != nil },
            set: { if !$0 { controller.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(controller.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        if !controller.authorized {
            ContentUnavailableView(
                "Kein Zugriff auf Erinnerungen",
                systemImage: "lock",
                description: Text("Einstellungen → Einkauf → Erinnerungen → Vollzugriff erlauben."))
        } else if !controller.listFound {
            ContentUnavailableView(
                "Liste nicht gefunden",
                systemImage: "list.bullet",
                description: Text("In Erinnerungen gibt es keine Liste „\(ReminderStore.listName)“."))
        } else if controller.open.isEmpty && controller.done.isEmpty {
            ContentUnavailableView(
                "Nichts zu kaufen",
                systemImage: "cart",
                description: Text("Die Liste ist leer."))
        } else {
            itemList
        }
    }

    private var itemList: some View {
        List {
            ForEach(controller.grouped) { group in
                Section {
                    ForEach(group.items) { item in
                        ItemRow(item: item) { Task { await controller.toggle(item) } }
                    }
                } header: {
                    Label(group.category.name, systemImage: group.category.symbol)
                        .font(.headline)
                }
            }

            if controller.open.isEmpty {
                Section {
                    Label("Alles erledigt", systemImage: "checkmark.seal.fill")
                        .font(.title2.bold())
                        .foregroundStyle(.green)
                        .padding(.vertical, 12)
                }
            }

            if !controller.done.isEmpty {
                Section("Erledigt – tippen zum Zurückholen") {
                    ForEach(controller.done) { item in
                        ItemRow(item: item) { Task { await controller.toggle(item) } }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .animation(.default, value: controller.open)
    }

    private var bottomBar: some View {
        Button {
            Task {
                if controller.shopping {
                    await controller.stopShopping()
                } else {
                    await controller.startShopping()
                }
            }
        } label: {
            Label(controller.shopping ? "Einkauf beenden" : "Einkauf starten",
                  systemImage: controller.shopping ? "stop.circle.fill" : "cart.fill")
                .font(.title3.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent)
        .tint(controller.shopping ? .red : .green)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .disabled(!controller.authorized || !controller.listFound)
        .background(.bar)
    }
}

/// Große Zeile, die sich auch mit einer Hand im Laden gut treffen lässt.
struct ItemRow: View {
    let item: ShoppingItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 30))
                    .foregroundStyle(item.done ? .green : .secondary)
                Text(item.title)
                    .font(.title3)
                    .strikethrough(item.done)
                    .foregroundStyle(item.done ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
