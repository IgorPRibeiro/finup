//
//  ShoppingListView.swift
//  finup
//

import SwiftUI

/// The account's one shopping list, the same on the site.
@MainActor
@Observable
final class ShoppingList {
    static let nameLimit = 100
    static let quantityLimit = 20

    let account: Account?
    var name = ""
    var quantity = ""
    private(set) var error: (any Error)?
    /// Sent and not yet answered, shown on top of the last reading.
    private var pending: [(id: UUID, changes: AccountChanges)] = []
    /// New items that failed, each with the account it was typed for.
    private var failed: [(owner: String?, item: AccountShoppingItem)] = []

    init(account: Account?) {
        self.account = account
    }

    var isUnavailable: Bool {
        account.map { $0.isActive && ($0.isUnreadable || $0.state == nil) } ?? false
    }

    /// This list outlives a sign out: items never go to another account.
    var unsent: [AccountShoppingItem] { failed.filter { $0.owner == owner }.map(\.item) }

    private var owner: String? { account?.credentials.map { "\($0.site.absoluteString) \($0.email)" } }

    private var shown: AccountState? {
        account?.state.map { state in pending.reduce(state) { $0.applying($1.changes) } }
    }

    /// What is still missing first, then what is done; each in creation order.
    var items: [AccountShoppingItem] {
        let all = shown?.shopping ?? []
        return all.filter { !$0.done } + all.filter(\.done)
    }

    func add() async {
        let cleanName = Self.clean(name, max: Self.nameLimit)
        guard !cleanName.isEmpty, shown != nil else { return }
        // The id is born here, so sending it again never creates it twice.
        let item = AccountShoppingItem(id: UUID().uuidString.lowercased(), name: cleanName,
                                       quantity: Self.clean(quantity, max: Self.quantityLimit), done: false)
        name = ""
        quantity = ""
        let owner = owner
        if await !put([item]) { failed.append((owner, item)) }
    }

    func retryUnsent() async {
        let owner = owner
        let items = unsent
        guard !items.isEmpty else { return }
        failed.removeAll { $0.owner == owner }
        if await !put(items) { failed.insert(contentsOf: items.map { (owner, $0) }, at: 0) }
    }

    private func put(_ items: [AccountShoppingItem]) async -> Bool {
        await send { _ in
            var changes = AccountChanges()
            changes.put.shopping = items
            return changes
        }
    }

    func toggle(_ item: AccountShoppingItem) async {
        let done = !item.done
        await update(item.id) { $0.done = done }
    }

    /// Only the fields changed in the form, so the other keeps what the site has now.
    func edit(_ item: AccountShoppingItem, name: String, quantity: String) async {
        let name = Self.clean(name, max: Self.nameLimit)
        let quantity = Self.clean(quantity, max: Self.quantityLimit)
        guard !name.isEmpty else { return }
        await update(item.id) {
            if name != item.name { $0.name = name }
            if quantity != item.quantity { $0.quantity = quantity }
        }
    }

    func delete(_ item: AccountShoppingItem) async {
        await send { _ in
            var changes = AccountChanges()
            changes.delete.shopping = [item.id]
            return changes
        }
    }

    /// Only what was seen as done and still is.
    func clearDone() async {
        let seen = Set(items.filter(\.done).map(\.id))
        await send { state in
            var changes = AccountChanges()
            changes.delete.shopping = state.shopping.filter { $0.done && seen.contains($0.id) }.map(\.id)
            return changes
        }
    }

    /// Changes the item as it is now; one already deleted is not brought back.
    private func update(_ id: String, _ change: @escaping (inout AccountShoppingItem) -> Void) async {
        await send { state in
            var changes = AccountChanges()
            if var item = state.shopping.first(where: { $0.id == id }) {
                change(&item)
                changes.put.shopping = [item]
            }
            return changes
        }
    }

    /// `build` runs twice: on what is on screen, to answer at once, and on the server's current state.
    @discardableResult
    private func send(_ build: @escaping @MainActor (AccountState) -> AccountChanges) async -> Bool {
        guard let account, let shown else { return false }
        let id = UUID()
        pending.append((id, build(shown)))
        error = nil
        defer { pending.removeAll { $0.id == id } }
        do {
            _ = try await account.commit { build($0) }
            return true
        } catch {
            self.error = error
            return false
        }
    }

    private static func clean(_ text: String, max: Int) -> String {
        AccountImport.name(text.trimmingCharacters(in: .whitespacesAndNewlines), max: max)
    }
}

struct ShoppingListView: View {
    @Bindable var list: ShoppingList
    @State private var editing: AccountShoppingItem?
    @FocusState private var focus: Field?

    private enum Field { case name, quantity }

    var body: some View {
        List {
            if let account = list.account, account.isActive {
                if account.isUnreadable {
                    UnavailableNote(text: AccountStatusView.unreadable).listRowBackground(Theme.card)
                } else {
                    AccountStatusView(account: account)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    if !list.isUnavailable { content(account) }
                }
            } else {
                UnavailableNote(text: "A lista de compras fica na conta do Finup Web.").listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .navigationTitle("Lista de compras")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await list.account?.refresh() }
        .sheet(item: $editing) { item in
            ShoppingEditView(item: item) { name, quantity in
                Task { await list.edit(item, name: name, quantity: quantity) }
            }
        }
    }

    @ViewBuilder private func content(_ account: Account) -> some View {
        let items = list.items
        Section {
            TextField("Item", text: $list.name)
                .focused($focus, equals: .name)
                .frame(minHeight: 44)
                .shoppingLimit($list.name, ShoppingList.nameLimit)
            TextField("Quantidade (opcional)", text: $list.quantity, prompt: Text("Quantidade (opcional), ex.: 500 g"))
                .focused($focus, equals: .quantity)
                .frame(minHeight: 44)
                .shoppingLimit($list.quantity, ShoppingList.quantityLimit)
        }
        .submitLabel(.done)
        .onSubmit {
            focus = .name
            Task { await list.add() }
        }
        .listRowBackground(Theme.card)

        if let error = list.error {
            AccountErrorNote(account: account, message: AccountWriteProblem.message(error),
                             isExpired: error as? AccountError == .expired, retry: "tentar de novo")
                .listRowBackground(Theme.card)
        }

        if !list.unsent.isEmpty {
            Section {
                Text("Não foram salvos: \(list.unsent.map(\.name).joined(separator: ", "))")
                    .foregroundStyle(Theme.redText)
                Button { Task { await list.retryUnsent() } } label: {
                    Text("Tentar de novo").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
            }
            .listRowBackground(Theme.card)
        }

        if items.isEmpty {
            Text("Nada na lista. Escreva o primeiro item acima.")
                .foregroundStyle(Theme.secondary)
                .listRowBackground(Theme.card)
        } else {
            Section {
                ForEach(items) { row($0) }
            }
            .listRowBackground(Theme.card)
        }

        if items.contains(where: \.done) {
            Section {
                Button { Task { await list.clearDone() } } label: {
                    Text("Limpar marcados").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    private func row(_ item: AccountShoppingItem) -> some View {
        Button { Task { await list.toggle(item) } } label: {
            HStack(spacing: 12) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.done ? Theme.green : Theme.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .strikethrough(item.done)
                        .foregroundStyle(item.done ? Theme.secondary : .white)
                    if !item.quantity.isEmpty {
                        Text(item.quantity).font(.footnote).strikethrough(item.done).foregroundStyle(Theme.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(item.done ? .isSelected : [])
        .swipeActions {
            deleteButton(item)
            editButton(item)
        }
        .contextMenu {
            editButton(item)
            deleteButton(item)
        }
    }

    private func editButton(_ item: AccountShoppingItem) -> some View {
        Button { editing = item } label: { Label("Editar", systemImage: "pencil") }
    }

    private func deleteButton(_ item: AccountShoppingItem) -> some View {
        Button(role: .destructive) { Task { await list.delete(item) } } label: { Label("Excluir", systemImage: "trash") }
            .tint(Theme.red) // the window's tint would win over the role
    }
}

private struct ShoppingEditView: View {
    let save: (String, String) -> Void
    @State private var name: String
    @State private var quantity: String
    @Environment(\.dismiss) private var dismiss

    init(item: AccountShoppingItem, save: @escaping (String, String) -> Void) {
        self.save = save
        _name = State(initialValue: item.name)
        _quantity = State(initialValue: item.quantity)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Item") {
                    TextField("Item", text: $name).shoppingLimit($name, ShoppingList.nameLimit)
                }
                .listRowBackground(Theme.card)
                Section("Quantidade (opcional)") {
                    TextField("Quantidade", text: $quantity, prompt: Text("Ex.: 500 g"))
                        .shoppingLimit($quantity, ShoppingList.quantityLimit)
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Editar item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        save(name, quantity)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

private extension View {
    /// The API counts UTF-16 units.
    func shoppingLimit(_ text: Binding<String>, _ max: Int) -> some View {
        onChange(of: text.wrappedValue) { _, new in
            if new.utf16.count > max { text.wrappedValue = AccountImport.name(new, max: max) }
        }
    }
}
