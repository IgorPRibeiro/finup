//
//  StatementReviewView.swift
//  finup
//

import SwiftUI

/// What would be saved, before anything is written. Solid cards (as in the
/// Dark design); Liquid Glass stays on the save button.
struct StatementReviewView: View {
    let flow: StatementImportFlow
    let preview: ImportPreview

    var body: some View {
        ReviewPage(title: saveTitle(preview.transactionsToImport.count),
                   canSave: !preview.transactionsToImport.isEmpty,
                   save: { flow.save(preview) }) {
            summary
            if let bill = preview.bill {
                BillNotice(bill: bill)
            }
            if let suffix = flow.accountMismatch(in: preview) {
                mismatchNotice(suffix)
            }
            if !preview.transactionsToImport.isEmpty && (preview.inverted || preview.signsLookInverted) {
                SignsNotice(inverted: preview.inverted, toggle: flow.toggleInverted)
            }
            ReviewRows(items: preview.transactionsToImport.indices) { index in
                let transaction = preview.transactionsToImport[index]
                return ReviewRow(date: transaction.date, description: transaction.description,
                                 amount: preview.amount(of: transaction))
            }
        }
    }

    // MARK: - Summary

    private var summary: some View {
        ReviewSummary(
            // A bill is named after the month it closes in.
            title: ImportFormat.month(preview.bill == nil ? preview.month.start : preview.month.end.addingTimeInterval(-1)),
            subtitle: [preview.bankName, preview.accountLabel].compactMap { $0 }.joined(separator: " · "),
            changeLabel: "Alterar banco e conta", change: flow.editAccount,
            counters: [("Novos", preview.transactionsToImport.count), ("Duplicados", preview.duplicatesSkipped.count),
                       ("Fora do mês", preview.outOfRangeSkipped.count)],
            credits: preview.totalCredits, debits: preview.totalDebits)
    }

    private func mismatchNotice(_ suffix: String) -> some View {
        ReviewNotice(symbol: "exclamationmark.triangle.fill", tint: .orange) {
            Text("O arquivo é da conta com final \(suffix), que não aparece em “\(preview.accountLabel ?? "")”.")
            Button(action: flow.editAccount) {
                Text("Alterar conta")
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
        }
    }
}

/// The review of an import into the account: the whole file, with the suggested categories.
struct AccountReviewView: View {
    let flow: StatementImportFlow
    let review: StatementImportFlow.AccountReview

    var body: some View {
        let amounts = review.rows.map { FinanceStore.money($0.cents) }
        let categories = Dictionary((flow.account?.state?.categories ?? []).map { ($0.id, $0.name) },
                                    uniquingKeysWith: { first, _ in first })
        ReviewPage(title: saveTitle(review.rows.count), canSave: !review.rows.isEmpty,
                   save: { flow.save(review) }) {
            ReviewSummary(
                title: period, subtitle: review.bank.name,
                changeLabel: "Alterar banco", change: flow.editAccount,
                counters: [("Novos", review.rows.count), ("Duplicados", review.duplicates)],
                credits: amounts.filter { $0 > 0 }.reduce(0, +), debits: amounts.filter { $0 < 0 }.reduce(0, +))
            if let bill = review.bill {
                BillNotice(bill: bill)
            }
            if review.cardFileOnOtherBank {
                ReviewNotice(symbol: "exclamationmark.triangle.fill", tint: .orange) {
                    Text("O arquivo parece ser de cartão de crédito, mas \(review.bank.name) não está cadastrado como cartão.")
                }
            }
            if !review.rows.isEmpty && (review.inverted || review.signsLookInverted) {
                SignsNotice(inverted: review.inverted, toggle: flow.toggleInverted)
            }
            ReviewRows(items: review.rows.indices) { index in
                let row = review.rows[index]
                return ReviewRow(date: (try? Date(row.date, strategy: .iso8601.year().month().day())) ?? .now,
                                 description: row.name, amount: amounts[index],
                                 category: categories[row.categoryId] ?? "Outros")
            }
        } footer: {
            if let error = review.error, let account = flow.account {
                AccountErrorNote(account: account, message: AccountWriteProblem.message(error),
                                 isExpired: error as? AccountError == .expired)
                    .card(radius: 16, padding: 14)
            }
        }
    }

    /// The month, or "de … a …" when the file covers more than one.
    private var period: String {
        guard let first = review.firstDay, let last = review.lastDay else { return "" }
        if SpendingSummary.calendar.isDate(first, equalTo: last, toGranularity: .month) { return ImportFormat.month(first) }
        let style = Date.FormatStyle(locale: ImportFormat.locale, timeZone: ImportFormat.utc)
            .day(.twoDigits).month(.twoDigits).year()
        return "De \(first.formatted(style)) a \(last.formatted(style))"
    }
}

// MARK: - Shared by both reviews

/// Scrolling content with the save button (and what went wrong) fixed below.
private struct ReviewPage<Content: View, Footer: View>: View {
    let title: String
    let canSave: Bool
    let save: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
                Text("Confira com o extrato original.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                footer
                ImportPrimaryButton(title: title, isEnabled: canSave, action: save)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}

extension ReviewPage where Footer == EmptyView {
    init(title: String, canSave: Bool, save: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, canSave: canSave, save: save, content: content, footer: { EmptyView() })
    }
}

private func saveTitle(_ count: Int) -> String {
    switch count {
    case 0: "Nada novo para salvar"
    case 1: "Salvar 1 lançamento"
    default: "Salvar \(count) lançamentos"
    }
}

private struct ReviewSummary: View {
    let title: String
    let subtitle: String
    let changeLabel: String
    let change: () -> Void
    let counters: [(title: String, value: Int)]
    let credits: Decimal
    let debits: Decimal

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.bold())
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: change) {
                    Text("Alterar")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(changeLabel)
            }

            HStack(spacing: 8) {
                ForEach(counters, id: \.title) { counter($0.title, $0.value) }
            }

            VStack(spacing: 8) {
                total("Entradas", credits, color: Theme.green)
                total("Saídas", debits, color: Theme.redText)
                Theme.separator.frame(height: 1)
                total("Total novo", credits + debits, emphasized: true)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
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

    private func total(_ title: String, _ value: Decimal, emphasized: Bool = false, color: Color = .white) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value == 0 ? ImportFormat.money(0) : Theme.signed(value))
                .monospacedDigit()
                .foregroundStyle(value == 0 ? .primary : color)
        }
        .font(emphasized ? .headline : .body)
        .accessibilityElement(children: .combine)
    }
}

private struct ReviewNotice<Content: View>: View {
    let symbol: String
    let tint: Color
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) { content }
        }
        .font(.subheadline)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }
}

/// Checks the rows read from a PDF bill against its printed total.
private struct BillNotice: View {
    let bill: StatementBill

    var body: some View {
        if bill.stated == bill.read {
            Text("A soma confere com o total da fatura.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            ReviewNotice(symbol: "exclamationmark.triangle.fill", tint: .orange) {
                Text("Os lançamentos desta fatura somam \(ImportFormat.money(-bill.stated)), mas só consegui ler \(ImportFormat.money(-bill.read)). Confira antes de importar.")
            }
        }
    }
}

private struct SignsNotice: View {
    let inverted: Bool
    let toggle: () -> Void

    var body: some View {
        ReviewNotice(symbol: inverted ? "arrow.up.arrow.down" : "exclamationmark.triangle.fill",
                     tint: inverted ? Theme.blue : .orange) {
            Text(inverted
                 ? "Sinais invertidos no arquivo inteiro. Nada foi salvo ainda."
                 : "Quase tudo veio como entrada. Num cartão, compra costuma ser saída.")
            Button(action: toggle) {
                Text(inverted ? "Voltar ao sinal do arquivo" : "Inverter sinais")
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
        }
        .onChange(of: inverted) { _, inverted in
            AccessibilityNotification.Announcement(inverted ? "Sinais invertidos" : "Sinal do arquivo").post()
        }
    }
}

private struct ReviewRows: View {
    let items: Range<Int>
    let row: (Int) -> ReviewRow

    var body: some View {
        if !items.isEmpty {
            Text("Novos lançamentos")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVStack(spacing: 0) {
                ForEach(items, id: \.self) { index in
                    row(index)
                        .overlay(alignment: .top) {
                            if index > 0 { Theme.separator.frame(height: 1).padding(.leading, 16) }
                        }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        }
    }
}

private struct ReviewRow: View {
    let date: Date
    let description: String
    let amount: Decimal
    var category: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(ImportFormat.day(date))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(description)
                    .lineLimit(2)
                if let category {
                    Text(category)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Text(Theme.signed(amount))
                .monospacedDigit()
                .fontWeight(.semibold)
                .foregroundStyle(amount > 0 ? Theme.green : .white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([ImportFormat.spokenDay(date), description, category, ImportFormat.money(amount)]
            .compactMap { $0 }.joined(separator: ", "))
    }
}
