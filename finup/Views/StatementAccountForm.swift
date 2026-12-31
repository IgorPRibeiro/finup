//
//  StatementAccountForm.swift
//  finup
//

import SwiftUI

/// With an account: only which of its banks the statement goes to.
struct AccountImportForm: View {
    @Bindable var flow: StatementImportFlow
    let account: Account

    var body: some View {
        Form {
            Section {
                AccountBankPicker(account: account, selection: $flow.bankID)
            } header: {
                Text("Banco")
            } footer: {
                Text("Os lançamentos vão para a sua conta e aparecem no site.")
            }
        }
        .safeAreaInset(edge: .bottom) {
            ImportPrimaryButton(title: "Continuar", isEnabled: flow.canContinue, action: flow.review)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
    }
}

/// Bank and account/card the statement belongs to. Both names are part of
/// the dedupe keys, so already used pairs are offered first.
struct StatementAccountForm: View {
    @Bindable var flow: StatementImportFlow
    @FocusState private var focused: Field?

    private enum Field { case bank, account }

    private static let otherTag = "\u{0}other"
    private static let editTag = "\u{0}edit"
    @State private var showsBanks = false
    @State private var otherBank = false

    /// A name outside the options (e.g. from `use(_:)`) also shows the field.
    private var showsBankField: Bool {
        otherBank || (!flow.bankName.isEmpty && !flow.bankOptions.contains(flow.bankName))
    }

    private var bankSelection: Binding<String> {
        Binding {
            showsBankField ? Self.otherTag : flow.bankName
        } set: {
            if $0 == Self.editTag { showsBanks = true; return }
            otherBank = $0 == Self.otherTag
            flow.bankName = otherBank ? "" : $0
            if otherBank { focused = .bank }
        }
    }

    var body: some View {
        Form {
            if let suffix = flow.fileAccountSuffix {
                Section {
                    Label("O arquivo é da conta com final \(suffix).", systemImage: "doc.text")
                    ForEach(flow.fileAccountCandidates, id: \.self) { account in
                        Button("Usar \(account.bankName) · \(account.accountLabel ?? "")") { flow.use(account) }
                    }
                    if !flow.accountLabel.contains(suffix) {
                        Button("Usar “final \(suffix)” como conta") { flow.accountLabel = "final \(suffix)" }
                    }
                }
            }

            Section {
                Picker("Banco", selection: bankSelection) {
                    if !showsBankField && flow.bankName.isEmpty { Text("Selecione").tag("") }
                    ForEach(flow.bankOptions, id: \.self) { Text($0).tag($0) }
                    Text("Outro banco…").tag(Self.otherTag)
                    Text("Editar bancos…").tag(Self.editTag)
                }
                .pickerStyle(.menu)
                if showsBankField {
                    TextField("Banco", text: $flow.bankName, prompt: Text("Nome do banco"))
                        .focused($focused, equals: .bank)
                        .submitLabel(.next)
                        .onSubmit { focused = .account }
                    if let spelling = flow.knownBankSpelling {
                        Button("Usar “\(spelling)”, já importado") { flow.bankName = spelling }
                    }
                }
                LabeledContent("Conta") {
                    TextField("Conta ou cartão", text: $flow.accountLabel, prompt: Text("Ex.: final 1234"))
                        .focused($focused, equals: .account)
                        .submitLabel(.continue)
                        .onSubmit(flow.review)
                }
                Toggle("Cartão de crédito", isOn: $flow.isCard)
            } header: {
                Text("Banco e conta")
            } footer: {
                if let problem = flow.formProblem {
                    Label(problem, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                } else {
                    Text("Use sempre o mesmo nome para a mesma conta: é ele que evita lançamentos duplicados.")
                }
            }
            .autocorrectionDisabled()

            if !flow.knownAccounts.isEmpty {
                Section("Já importados") {
                    ForEach(flow.knownAccounts, id: \.self) { account in
                        Button {
                            flow.use(account)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.bankName)
                                    if let label = account.accountLabel {
                                        Text(label)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if flow.isSelected(account) {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.blue)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .tint(.primary)
                        .accessibilityAddTraits(flow.isSelected(account) ? .isSelected : [])
                    }
                }
            }
        }
        .sheet(isPresented: $showsBanks) { MyBanksView() }
        .safeAreaInset(edge: .bottom) {
            ImportPrimaryButton(title: "Continuar", isEnabled: flow.canContinue, action: flow.review)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
    }
}
