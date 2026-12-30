//
//  AccountView.swift
//  finup
//

import SwiftUI

/// Conta: Entrar, or who is signed in, how fresh the data is and Sair.
struct AccountView: View {
    let store: FinanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var addingBank = false
    @State private var uploading = false

    var body: some View {
        NavigationStack {
            Group {
                if let account = store.account {
                    if account.isUnreadable {
                        UnavailableNote(text: AccountStatusView.unreadable).padding(16)
                    } else if let credentials = account.credentials, credentials.cookie != nil {
                        details(account, credentials)
                    } else {
                        LoginView(account: account)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Conta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            // Out here: an expired session swaps the list for Entrar, not the form.
            .sheet(isPresented: $addingBank) {
                if let account = store.account { NewBankView(account: account) }
            }
            .sheet(isPresented: $uploading) {
                if let account = store.account { LocalUploadView(store: store, account: account) }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func details(_ account: Account, _ credentials: AccountCredentials) -> some View {
        List {
            Section {
                LabeledContent("E-mail", value: credentials.email)
                LabeledContent("Endereço", value: credentials.site.absoluteString)
                if let updatedAt = account.updatedAt {
                    Text("Atualizado \(AccountStatusView.when(updatedAt))")
                }
                if let failure = account.refreshError {
                    Text(failure.message).foregroundStyle(Theme.redText)
                }
            }
            .listRowBackground(Theme.card)

            if !store.balances.isEmpty {
                Section("Saldo nos bancos") {
                    BankBalanceList(balances: store.balances)
                }
                .listRowBackground(Theme.card)
            }

            if account.state != nil {
                Section {
                    Button { addingBank = true } label: {
                        Label("Adicionar banco", systemImage: "plus").frame(minHeight: 44)
                    }
                    Button { uploading = true } label: {
                        Label("Enviar o que está neste iPhone", systemImage: "arrow.up.circle").frame(minHeight: 44)
                    }
                }
                .listRowBackground(Theme.card)
            }

            Section {
                SignOutButton(account: account) { dismiss() }
            } footer: {
                if store.localOnlyCount > 0 { Text(Self.localOnly(store.localOnlyCount)) }
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .refreshable { await account.refresh() }
    }

    static func localOnly(_ count: Int) -> String {
        count == 1 ? "1 lançamento está só neste iPhone." : "\(count) lançamentos estão só neste iPhone."
    }
}
