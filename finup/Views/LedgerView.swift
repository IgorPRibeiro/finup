//
//  LedgerView.swift
//  finup
//

import SwiftUI

/// Extrato: one month at a time, balance, (future) categories and the
/// movements grouped by day.
struct LedgerView: View {
    let store: FinanceStore
    /// First day of the month shown; `nil` = month of the latest movement.
    @Binding var selectedMonth: Date?
    @Binding var filter: Filter
    /// Bank name shown; `nil` = all banks.
    @Binding var bank: String?
    @State private var query = ""
    @State private var searching = false
    @FocusState private var searchFocused: Bool

    enum Filter: String, CaseIterable { case all = "Todos", income = "Entradas", spending = "Saídas" }

    /// The chosen bank, or `nil` when it no longer exists.
    private var activeBank: String? { bank.flatMap { store.banks.contains($0) ? $0 : nil } }

    private var month: Date { selectedMonth ?? Self.monthStart(store.reference) }

    var body: some View {
        let days = FinanceStore.days(store.movements, inMonthOf: month, bank: activeBank)
            .map { (day: $0.day, items: $0.items.filter(matches)) }
            .filter { !$0.items.isEmpty }
        let count = days.reduce(0) { $0 + $1.items.count }

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                monthSwitcher
                bankPicker
                balance
                categories
                HStack(alignment: .firstTextBaseline) {
                    Text("Lançamentos").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(count == 1 ? "1 lançamento" : "\(count) lançamentos")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 4)
                Picker("Filtro", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                if store.loadFailed {
                    UnavailableNote(text: "Os dados ainda não estão disponíveis. Desbloqueie o aparelho e abra o app de novo.")
                        .card(radius: 18)
                } else if days.isEmpty {
                    Text(query.isEmpty ? "Nenhum lançamento neste mês." : "Nada encontrado para “\(query)” neste mês.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .card(radius: 18)
                }
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(days, id: \.day) { group in
                        dayGroup(group.day, group.items)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .contentMargins(.bottom, 120, for: .scrollContent)
        .background(Theme.background)
    }

    private func matches(_ movement: Movement) -> Bool {
        let kind = switch filter {
        case .all: true
        case .income: movement.amount > 0 && !movement.isRefund
        case .spending: movement.amount < 0 || movement.isRefund
        }
        return kind && Self.matches(movement, query: query)
    }

    /// Local search over description and amount ("mercado", "204,4", "1850").
    /// Case/accent-insensitive; dots are ignored so "1.850" and "1850" both work.
    static func matches(_ movement: Movement, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if movement.title.range(of: q, options: options) != nil { return true }
        let amount = ImportFormat.money(abs(movement.amount)).replacingOccurrences(of: ".", with: "")
        return amount.contains(q.replacingOccurrences(of: ".", with: ""))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Extrato")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        searching.toggle()
                        if !searching { query = "" }
                    }
                } label: {
                    Image(systemName: searching ? "xmark" : "magnifyingglass")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Theme.card, in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(searching ? "Fechar busca" : "Buscar lançamentos")
            }
            if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary).accessibilityHidden(true)
                    TextField("Descrição ou valor", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Theme.card, in: .rect(cornerRadius: 12))
                .transition(.opacity.combined(with: .move(edge: .top)))
                .onAppear { searchFocused = true }
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 16)
    }

    // MARK: - Month

    private var monthSwitcher: some View {
        let first = store.movements.last.map { Self.monthStart($0.date) }
        let last = Self.monthStart(store.reference)
        return HStack {
            monthButton("chevron.left", "Mês anterior", enabled: first.map { month > $0 } ?? false, step: -1)
            Spacer()
            Text(ImportFormat.month(month))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            monthButton("chevron.right", "Próximo mês", enabled: month < last, step: 1)
        }
        .padding(2)
        .background(Theme.card, in: .rect(cornerRadius: 14))
    }

    @ViewBuilder private var bankPicker: some View {
        if store.banks.count > 1 {
            Menu {
                Picker("Banco", selection: $bank) {
                    Text("Todos os bancos").tag(String?.none)
                    ForEach(store.banks, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            } label: {
                HStack {
                    Text(activeBank ?? "Todos os bancos").font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.footnote)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Theme.card, in: .rect(cornerRadius: 14))
                .contentShape(.rect)
            }
            .foregroundStyle(.white)
            .accessibilityLabel("Banco")
            .accessibilityValue(activeBank ?? "Todos os bancos")
        }
    }

    private func monthButton(_ symbol: String, _ label: String, enabled: Bool, step: Int) -> some View {
        Button {
            selectedMonth = SpendingSummary.calendar.date(byAdding: .month, value: step, to: month)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .foregroundStyle(enabled ? .white : Theme.strong)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    static func monthStart(_ date: Date) -> Date {
        SpendingSummary.calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    // MARK: - Cards

    private var balance: some View {
        let balance = SpendingSummary.monthBalance(
            activeBank == nil ? store.points : FinanceStore.points(store.movements.filter { $0.bankName == activeBank }),
            containing: month)
        let monthName = ImportFormat.month(month).components(separatedBy: " ").first?.lowercased() ?? ""
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Saldo de \(monthName)").font(.subheadline).foregroundStyle(Theme.secondary)
                BigAmount(value: balance.leftover, size: 38)
                if let note = Self.savingsNote(balance) {
                    Text(note.text)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(note.good ? Theme.green : Theme.redText)
                }
            }
            .accessibilityElement(children: .combine)
            AdaptiveRow(spacing: 1) {
                totalTile("Entradas", Theme.signed(balance.income), Theme.green)
                totalTile("Saídas", Theme.signed(-balance.spent), Theme.redText)
            }
            .clipShape(.rect(cornerRadius: 14))
        }
        .card()
    }

    private func totalTile(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(Theme.tertiary)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised)
        .accessibilityElement(children: .combine)
    }

    /// "Você guardou 53% do que entrou" or how much went over the income.
    static func savingsNote(_ balance: MonthBalance) -> (text: String, good: Bool)? {
        guard balance.income > 0 else { return nil }
        if balance.leftover >= 0 {
            let percent = (balance.leftover / balance.income as NSDecimalNumber).doubleValue
            return ("Você guardou \(percent.formatted(.percent.precision(.fractionLength(0)).locale(ImportFormat.locale))) do que entrou", true)
        }
        return ("Você gastou \(ImportFormat.money(-balance.leftover)) além do que entrou", false)
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Para onde foi o dinheiro").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            UnavailableNote(text: "As categorias ainda não existem no Finup. Quando existirem, os gastos do mês aparecem aqui por categoria.")
        }
        .card()
    }

    private func dayGroup(_ day: Date, _ items: [Movement]) -> some View {
        let net = FinanceStore.points(items).reduce(Decimal(0)) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Self.dayTitle(day).uppercased(with: ImportFormat.locale)).font(.footnote.weight(.semibold)).tracking(0.5)
                Spacer()
                Text(Theme.signed(net)).font(.footnote.monospacedDigit())
            }
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, movement in
                    MovementRow(movement: movement, meta: movement.source, badge: movement.isTransfer ? "Transferência" : movement.isRefund ? "Estorno" : movement.isVoiceEntry ? "Voz" : "Importado")
                        .contextMenu {
                            Button(movement.isTransfer ? "Não é transferência" : "Marcar como transferência",
                                   systemImage: "arrow.left.arrow.right") {
                                store.setTransfer(movement, !movement.isTransfer)
                            }
                        }
                        .overlay(alignment: .top) {
                            if index > 0 { Theme.separator.frame(height: 1).padding(.leading, 52) }
                        }
                }
            }
            .padding(.horizontal, 16)
            .background(Theme.card, in: .rect(cornerRadius: 18))
        }
    }

    /// "Hoje", "Ontem" or "Qua, 11 nov".
    static func dayTitle(_ day: Date) -> String {
        let relative = HomeView.relativeDay(day)
        guard relative != "Hoje", relative != "Ontem" else { return relative }
        let weekday = Theme.short(day, Theme.utcStyle.weekday(.abbreviated))
        return weekday.prefix(1).uppercased() + weekday.dropFirst() + ", " + relative
    }
}
