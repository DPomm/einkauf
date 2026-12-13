import Combine
import EventKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: ShoppingController
    @Environment(\.scenePhase) private var scenePhase
    @State private var adding = false
    @State private var newText = ""
    @State private var newQuantity = ""
    @FocusState private var focus: Field?

    private enum Field { case name, quantity }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if adding {
                addPanel
            } else {
                bottomBar
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .preferredColorScheme(.light)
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

    // MARK: Kopf mit Laden-Wahl

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            if controller.shops.count > 1 {
                HStack(spacing: 8) {
                    ForEach(controller.shops, id: \.self) { shop in
                        ShopChip(name: shop,
                                 selected: shop == controller.selectedShop,
                                 locked: controller.shopping) {
                            Task { await controller.select(shop) }
                        }
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(controller.selectedShop)
                    .font(.system(size: 30, weight: .heavy))
                Spacer()
                if controller.listFound {
                    Text(controller.open.isEmpty ? "alles erledigt" : "\(controller.open.count) offen")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color.white.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        if !controller.authorized {
            hint("Kein Zugriff auf Erinnerungen", systemImage: "lock",
                 text: "Einstellungen → Einkauf → Erinnerungen → Vollzugriff erlauben.")
        } else if controller.shops.isEmpty {
            hint("Keine Laden-Listen gefunden", systemImage: "list.bullet",
                 text: "In Erinnerungen fehlen die Listen „\(ReminderStore.shopNames.joined(separator: "“, „"))“.")
        } else if !controller.listFound {
            hint("Liste nicht gefunden", systemImage: "list.bullet",
                 text: "In Erinnerungen gibt es keine Liste „\(controller.selectedShop)“.")
        } else if controller.open.isEmpty && controller.done.isEmpty {
            ScrollView {
                hint("Nichts zu kaufen", systemImage: "cart",
                     text: "Die Liste „\(controller.selectedShop)“ ist leer.")
                    .padding(.top, 80)
            }
            .refreshable { await controller.reload() }
        } else {
            itemList
        }
    }

    private func hint(_ title: String, systemImage: String, text: String) -> some View {
        ContentUnavailableView(title, systemImage: systemImage, description: Text(text))
            .foregroundStyle(Theme.muted)
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(controller.grouped) { group in
                    SectionTitle(text: group.category.name)
                    Card {
                        ForEach(group.items) { item in
                            ItemRow(item: item, last: item.id == group.items.last?.id) {
                                Task { await controller.toggle(item) }
                            }
                        }
                    }
                }

                if controller.open.isEmpty {
                    Card {
                        Label("Alles erledigt", systemImage: "checkmark.seal.fill")
                            .font(.title2.bold())
                            .foregroundStyle(Theme.green)
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                    .padding(.top, 16)
                }

                if !controller.done.isEmpty {
                    SectionTitle(text: "Erledigt – tippen zum Zurückholen")
                    Card {
                        ForEach(controller.done) { item in
                            ItemRow(item: item, last: item.id == controller.done.last?.id) {
                                Task { await controller.toggle(item) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .animation(.default, value: controller.open)
            .animation(.default, value: controller.done)
        }
        .refreshable { await controller.reload() }
    }

    // MARK: Startknopf

    private var bottomBar: some View {
        HStack(spacing: 10) {
            startButton
            Button {
                withAnimation(.easeOut(duration: 0.2)) { adding = true }
                focus = .name
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.green)
                    .frame(width: 52, height: 52)
                    .background(Theme.greenSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Artikel hinzufügen")
            .disabled(!controller.authorized || !controller.listFound)
            .opacity(controller.authorized && controller.listFound ? 1 : 0.4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Color.white.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private var startButton: some View {
        Button {
            Task {
                if controller.shopping {
                    await controller.stopShopping()
                } else {
                    await controller.startShopping()
                }
            }
        } label: {
            Text(controller.shopping
                 ? "Einkauf läuft · tippen zum Beenden"
                 : "Einkauf bei \(controller.selectedShop) starten")
                .font(.system(size: 17, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(controller.shopping ? Theme.green : Theme.ink,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!controller.authorized || !controller.listFound)
        .opacity(controller.authorized && controller.listFound ? 1 : 0.4)
    }

    // MARK: Eingabe

    private var canAdd: Bool {
        !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var addPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Zu \(controller.selectedShop) hinzufügen".uppercased())
                .font(.system(size: 13, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                TextField("Artikel", text: $newText)
                    .font(.system(size: 18, weight: .medium))
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
                    .onSubmit { submit() }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(focus == .name ? Theme.ink : Theme.line, lineWidth: focus == .name ? 2 : 1))
                TextField("Menge", text: $newQuantity)
                    .font(.system(size: 18, weight: .bold))
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .quantity)
                    .onChange(of: newQuantity) { _, value in
                        let digits = String(value.filter(\.isNumber).prefix(5))
                        if digits != value { newQuantity = digits }
                    }
                    .frame(width: 76)
                    .frame(minHeight: 48)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(focus == .quantity ? Theme.ink : Theme.line, lineWidth: focus == .quantity ? 2 : 1))
            }
            HStack {
                Text("Menge: nur Zahl, darf leer bleiben")
                Spacer()
                Text("Mehrere: Brot, 10 Erbsen")
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                Button {
                    focus = nil
                    newText = ""
                    newQuantity = ""
                    withAnimation(.easeOut(duration: 0.2)) { adding = false }
                } label: {
                    Text("Fertig")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                Button { submit() } label: {
                    Text("Hinzufügen")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .disabled(!canAdd)
                .opacity(canAdd ? 1 : 0.4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color.white.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func submit() {
        guard canAdd else { return }
        let text = newText
        let quantity = newQuantity
        newText = ""
        newQuantity = ""
        focus = .name
        Task { await controller.add(text: text, quantityField: quantity) }
    }
}

// MARK: Bausteine

/// Runder Knopf für einen Laden. Während des Einkaufs sind die anderen Läden gesperrt.
struct ShopChip: View {
    let name: String
    let selected: Bool
    let locked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(name)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .background(selected ? Theme.ink : Theme.chip, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(locked && !selected)
        .opacity(locked && !selected ? 0.4 : 1)
    }
}

struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 13, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 4)
            .padding(.top, 16)
            .padding(.bottom, 6)
    }
}

/// Weiße Karte mit runden Ecken für einen Bereich.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Große Zeile, die sich auch mit einer Hand im Laden gut treffen lässt.
struct ItemRow: View {
    let item: ShoppingItem
    var last = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    if item.done {
                        Circle().fill(Theme.green).frame(width: 24, height: 24)
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle().strokeBorder(Theme.faded, lineWidth: 2).frame(width: 22, height: 22)
                    }
                }
                .frame(width: 24, height: 24)
                Text(item.title)
                    .font(.system(size: 18, weight: item.done ? .regular : .medium))
                    .strikethrough(item.done)
                    .foregroundStyle(item.done ? Theme.faded : Theme.ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let quantity = item.quantity {
                    Text("\(quantity)")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(item.done ? Theme.faded : Theme.ink)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            if !last { Theme.rowLine.frame(height: 1).padding(.leading, 54) }
        }
    }
}
