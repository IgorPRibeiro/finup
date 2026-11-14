//
//  StatementAccountForm.swift
//  finup
//

import SwiftUI

/// Bank and account/card the statement belongs to. Both names are part of
/// the dedupe keys, so already used pairs are offered first.
struct StatementAccountForm: View {
    @Bindable var flow: StatementImportFlow
    @FocusState private var focused: Field?

    private enum Field { case bank, account }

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
                LabeledContent("Banco") {
                    TextField("Banco", text: $flow.bankName, prompt: Text("Ex.: Banco do Brasil"))
                        .focused($focused, equals: .bank)
                        .submitLabel(.next)
                        .onSubmit { focused = .account }
                }
                if let spelling = flow.knownBankSpelling {
                    Button("Usar “\(spelling)”, já importado") { flow.bankName = spelling }
                }
                LabeledContent("Conta") {
                    TextField("Conta ou cartão", text: $flow.accountLabel, prompt: Text("Ex.: final 1234"))
                        .focused($focused, equals: .account)
                        .submitLabel(.continue)
                        .onSubmit(flow.review)
                }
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
        .safeAreaInset(edge: .bottom) {
            ImportPrimaryButton(title: "Continuar", isEnabled: flow.canContinue, action: flow.review)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
    }
}
