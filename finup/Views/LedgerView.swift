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
    @State private var selectedMonth: Date?
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable { case all = "Todos", income = "Entradas", spending = "Saídas" }

    private var month: Date { selectedMonth ?? Self.monthStart(store.reference) }

    var body: some View {
        let days = FinanceStore.days(store.movements, inMonthOf: month)
            .map { (day: $0.day, items: $0.items.filter(matches)) }
            .filter { !$0.items.isEmpty }
        let count = days.reduce(0) { $0 + $1.items.count }

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Extrato")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 4)
                    .padding(.top, 16)
                monthSwitcher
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

                if days.isEmpty {
                    Text("Nenhum lançamento neste mês.")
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
        switch filter {
        case .all: true
        case .income: movement.amount > 0
        case .spending: movement.amount < 0
        }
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
        let balance = SpendingSummary.monthBalance(store.points, containing: month)
        let monthName = ImportFormat.month(month).components(separatedBy: " ").first?.lowercased() ?? ""
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Saldo de \(monthName)").font(.subheadline).foregroundStyle(Theme.secondary)
                BigAmount(value: balance.leftover)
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
        let net = items.reduce(Decimal(0)) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Self.dayTitle(day)).font(.footnote.weight(.semibold))
                Spacer()
                Text(Theme.signed(net)).font(.footnote.monospacedDigit())
            }
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, movement in
                    MovementRow(movement: movement, meta: movement.source, badge: "Importado")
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
