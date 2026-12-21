//
//  MyBanksView.swift
//  finup
//

import CoreData
import SwiftUI

/// "Meus bancos": which banks the pickers offer. Removing never deletes movements.
struct MyBanksView: View {
    @State private var list = BankList.shared
    @State private var counts: [String: Int] = [:]
    @State private var newBank = ""
    @Environment(\.dismiss) private var dismiss

    private var known: [String] { Array(counts.keys) }
    private var hasPipe: Bool { newBank.contains("|") }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let banks = list.banks(known: known)
                    if banks.isEmpty {
                        Text("Nenhum banco na lista. Adicione abaixo.").foregroundStyle(Theme.secondary)
                    }
                    ForEach(banks, id: \.self) { bank in
                        HStack {
                            Text(bank)
                            Spacer()
                            if let n = counts[bank], n > 0 {
                                Text(n == 1 ? "1 lançamento" : "\(n) lançamentos").foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .onDelete { list.remove(at: $0, known: known) }
                    .onMove { list.move(from: $0, to: $1, known: known) }
                } footer: {
                    Text("Só estes bancos aparecem ao lançar e importar. Remover não apaga lançamentos.")
                }
                .listRowBackground(Theme.card)

                Section {
                    // Own ids: a row sharing its id with "Meus bancos" moves there without edit controls.
                    ForEach(list.available(known: known), id: \.addRowID) { bank in
                        Button { list.add(bank, known: known) } label: {
                            Label(bank, systemImage: "plus.circle.fill")
                                .foregroundStyle(.white, Theme.green)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Adicionar \(bank)")
                    }
                    HStack {
                        TextField("Outro banco…", text: $newBank)
                            .submitLabel(.done)
                            .onSubmit(addTyped)
                        if !newBank.isEmpty {
                            Button("Adicionar", action: addTyped).buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Adicionar")
                } footer: {
                    if hasPipe { Text("Não use o caractere “|”.").foregroundStyle(Theme.redText) }
                }
                .listRowBackground(Theme.card)
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Meus bancos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .onAppear(perform: loadCounts)
        }
        .preferredColorScheme(.dark)
    }

    private func addTyped() {
        if list.add(newBank, known: known) { newBank = "" }
    }

    /// Movements per bank, voice entries excluded. Nothing when the store is not open.
    private func loadCounts() {
        let persistence = PersistenceController.shared
        guard persistence.loadError == nil, !persistence.container.persistentStoreCoordinator.persistentStores.isEmpty else { return }
        let request = NSFetchRequest<NSDictionary>(entityName: "ImportedTransaction")
        request.resultType = .dictionaryResultType
        request.predicate = NSPredicate(format: "bankName != '' AND (importBatchID == nil OR importBatchID != %@)",
                                        VoiceBatchConstants.batchID as CVarArg)
        let count = NSExpressionDescription()
        count.name = "n"
        count.expression = NSExpression(forFunction: "count:", arguments: [NSExpression(forKeyPath: "bankName")])
        count.expressionResultType = .integer64AttributeType
        request.propertiesToFetch = ["bankName", count]
        request.propertiesToGroupBy = ["bankName"]
        let rows = (try? persistence.container.viewContext.fetch(request)) ?? []
        counts = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
            (row["bankName"] as? String).map { ($0, row["n"] as? Int ?? 0) }
        })
    }
}

private extension String {
    var addRowID: String { "add|" + self }
}
