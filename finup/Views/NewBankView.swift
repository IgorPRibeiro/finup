//
//  NewBankView.swift
//  finup
//

import SwiftUI

/// The account's banks plus "Novo banco…", which saves one and selects it.
struct AccountBankPicker: View {
    let account: Account
    @Binding var selection: String?
    @State private var adding = false

    private static let newTag = "\u{0}new"

    var body: some View {
        let banks = account.state?.banks ?? []
        let current = banks.contains { $0.id == selection } ? selection : nil
        Picker("Banco", selection: Binding(get: { current ?? "" }, set: {
            if $0 == Self.newTag { adding = true } else { selection = $0 }
        })) {
            if current == nil { Text("Selecione").tag("") }
            ForEach(banks) { Text($0.name).tag($0.id) }
            Text("Novo banco…").tag(Self.newTag)
        }
        .pickerStyle(.menu)
        .sheet(isPresented: $adding) { NewBankView(account: account) { selection = $0 } }
    }
}

/// Adds a bank to the account (`BankDialog` on the site, without color and balance).
struct NewBankView: View {
    let account: Account
    var onSaved: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    /// Born with the form: trying again after a failure never creates two.
    @State private var id = UUID().uuidString.lowercased()
    @State private var name = ""
    @State private var type = AccountBank.Kind.checking
    @State private var busy = false
    @State private var error: (any Error)?
    @State private var problem: String?

    private static let types: [AccountBank.Kind] = [.checking, .digital, .savings, .card, .cash]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nome do banco", text: $name, prompt: Text("Ex.: Banco Demo"))
                        .accessibilityLabel("Nome do banco")
                        .autocorrectionDisabled()
                        .onChange(of: name) {
                            problem = nil
                            while name.utf16.count > 60 { name.removeLast() }
                        }
                    Picker("Tipo", selection: $type) {
                        ForEach(Self.types, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } footer: {
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
                    }
                }
                if let error {
                    Section {
                        AccountErrorNote(account: account, message: AccountWriteProblem.message(error),
                                         isExpired: error as? AccountError == .expired)
                    }
                }
            }
            .navigationTitle("Novo banco")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView().accessibilityLabel("Salvando…")
                    } else {
                        Button("Adicionar", action: save)
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .preferredColorScheme(.dark)
    }

    private func save() {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return report("Informe o nome.") }
        guard !account.isUnreadable, account.state != nil else { return report(AccountStatusView.unreadable) }
        busy = true
        error = nil
        problem = nil
        Task {
            defer { busy = false }
            do {
                var taken = false
                let skipped = try await account.commit { [id, type] state in
                    var changes = AccountChanges()
                    let others = state.banks.filter { $0.id != id }
                    taken = others.contains {
                        $0.name.lowercased(with: ImportFormat.locale) == name.lowercased(with: ImportFormat.locale)
                    }
                    if !taken {
                        changes.put.banks = [AccountBank(id: id, name: name, type: type, color: "#0A84FF",
                                                         initialCents: 0, main: others.isEmpty)]
                    }
                    return changes
                }
                if taken { return report("Já existe um banco com esse nome. Escolha outro.") }
                if skipped.contains(id) { throw AccountError.rejected }
                onSaved(id)
                dismiss()
            } catch {
                self.error = error
            }
        }
    }

    private func report(_ message: String) {
        problem = message
        AccessibilityNotification.Announcement(message).post()
    }
}
