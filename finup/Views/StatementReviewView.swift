//
//  StatementReviewView.swift
//  finup
//

import SwiftUI

/// What would be saved, before anything is written. Liquid Glass only on the
/// summary card and the save button; the list stays on a solid background.
struct StatementReviewView: View {
    let flow: StatementImportFlow
    let preview: ImportPreview

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary
                if let suffix = flow.accountMismatch(in: preview) {
                    mismatchNotice(suffix)
                }
                transactions
                Text("Confira com o extrato original. Lançamentos idênticos sem identificador do banco podem ser tratados como duplicados.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            ImportPrimaryButton(title: saveTitle, isEnabled: !preview.transactionsToImport.isEmpty) {
                flow.save(preview)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private var saveTitle: String {
        switch preview.transactionsToImport.count {
        case 0: "Nada novo para salvar"
        case 1: "Salvar 1 lançamento"
        case let count: "Salvar \(count) lançamentos"
        }
    }

    // MARK: - Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ImportFormat.month(preview.month.start))
                        .font(.title2.bold())
                    Text([preview.bankName, preview.accountLabel].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: flow.editAccount) {
                    Text("Alterar")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Alterar banco e conta")
            }

            HStack(spacing: 8) {
                counter("Novos", preview.transactionsToImport.count)
                counter("Duplicados", preview.duplicatesSkipped.count)
                counter("Fora do mês", preview.outOfRangeSkipped.count)
            }

            VStack(spacing: 8) {
                total("Entradas", preview.totalCredits)
                total("Saídas", preview.totalDebits)
                Divider()
                total("Total novo", preview.netTotal, emphasized: true)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    private func counter(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number)
                .font(.title3.bold().monospacedDigit())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func total(_ title: String, _ value: Decimal, emphasized: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(ImportFormat.money(value))
                .monospacedDigit()
        }
        .font(emphasized ? .headline : .body)
        .accessibilityElement(children: .combine)
    }

    private func mismatchNotice(_ suffix: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text("O arquivo é da conta com final \(suffix), que não aparece em “\(preview.accountLabel ?? "")”.")
                Button(action: flow.editAccount) {
                    Text("Alterar conta")
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
            }
        }
        .font(.subheadline)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    // MARK: - Transactions

    @ViewBuilder private var transactions: some View {
        if !preview.transactionsToImport.isEmpty {
            Text("Novos lançamentos")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVStack(spacing: 0) {
                ForEach(preview.transactionsToImport.indices, id: \.self) { index in
                    row(preview.transactionsToImport[index])
                        .overlay(alignment: .top) {
                            if index > 0 { Divider().padding(.leading, 16) }
                        }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        }
    }

    private func row(_ transaction: ParsedTransaction) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(ImportFormat.day(transaction.date))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(transaction.description)
                .lineLimit(2)
            Spacer(minLength: 8)
            Text(ImportFormat.money(transaction.amount))
                .monospacedDigit()
                .fontWeight(transaction.amount > 0 ? .semibold : .regular)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ImportFormat.spokenDay(transaction.date)), \(transaction.description), \(ImportFormat.money(transaction.amount))")
    }
}
