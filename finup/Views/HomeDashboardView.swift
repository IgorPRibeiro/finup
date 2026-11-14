//
//  HomeDashboardView.swift
//  finup
//

import SwiftUI
import Charts

/// Home header: what is left of this month's income and spending charts by
/// day, week and month. Hosted as the transactions table header.
struct HomeDashboardView: View {
    var movements: [(date: Date, amount: Decimal)]
    @State private var period: SpendingPeriod = .day

    private static let card = Color(red: 0.118, green: 0.118, blue: 0.118)
    private static let blue = Color(red: 0.145, green: 0.388, blue: 0.922)
    private static let purple = Color(red: 0.576, green: 0.2, blue: 0.918)
    private static let green = Color(red: 0.133, green: 0.773, blue: 0.369)
    private static let red = Color(red: 0.937, green: 0.267, blue: 0.267)

    /// Charts end at the latest imported movement, so an older statement is
    /// still shown instead of empty bars for the current month.
    private var reference: Date { movements.map(\.date).max() ?? Date() }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            balanceCard
            spendingCard
            Text("Lançamentos importados")
                .font(.headline)
            if movements.isEmpty {
                Text("Importe um extrato OFX ou CSV para começar.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 16)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, Locale(identifier: "pt_BR"))
    }

    // MARK: - Month balance

    private var balanceCard: some View {
        let balance = SpendingSummary.monthBalance(movements, containing: reference)
        let covered = min(balance.spent, balance.income)
        let slices: [(name: String, value: Decimal, color: Color)] = [
            ("Gasto", covered, Self.purple),
            ("Sobra", max(balance.leftover, 0), Self.green),
            ("Além das entradas", max(-balance.leftover, 0), Self.red),
        ].filter { $0.value > 0 }

        return VStack(alignment: .leading, spacing: 14) {
            Text("Sobra de \(Self.label(reference, "MMMM 'de' yyyy"))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 20) {
                ZStack {
                    Chart(slices, id: \.name) { slice in
                        SectorMark(angle: .value("Valor", Self.double(slice.value)), innerRadius: .ratio(0.72), angularInset: 2)
                            .cornerRadius(4)
                            .foregroundStyle(slice.color)
                    }
                    .chartBackground { _ in
                        if slices.isEmpty { Circle().stroke(.white.opacity(0.12), lineWidth: 14).padding(7) }
                    }
                    VStack(spacing: 0) {
                        Text(balance.income > 0 ? "\(Int(Self.double(balance.spent / balance.income) * 100))%" : "—")
                            .font(.title3.bold())
                        Text("gasto").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 112, height: 112)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Gasto de \(Self.money(balance.spent)) sobre entradas de \(Self.money(balance.income))")

                VStack(alignment: .leading, spacing: 8) {
                    Text(Self.money(balance.leftover))
                        .font(.title2.bold())
                        .foregroundStyle(balance.leftover < 0 ? Self.red : Self.green)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    legend("Entradas (salário e bônus)", balance.income, Self.green)
                    legend("Saídas", balance.spent, Self.purple)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func legend(_ title: String, _ value: Decimal, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(Self.money(value)).font(.subheadline.weight(.semibold))
            }
        }
    }

    // MARK: - Spending chart

    private var spendingCard: some View {
        let buckets = SpendingSummary.buckets(movements, period: period, endingAt: reference)
        let format = switch period {
        case .day: "EEE"
        case .week: "dd/MM"
        case .month: "MMM"
        }
        let current = buckets.last?.spent ?? 0
        let average = buckets.reduce(Decimal(0)) { $0 + $1.spent } / Decimal(buckets.count)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Gastos").font(.headline)
                Spacer()
                Text(Self.money(current)).font(.headline)
            }
            Text("Média de \(Self.money(average)) por \(period.rawValue.lowercased())")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Período", selection: $period) {
                ForEach(SpendingPeriod.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            Chart(buckets) { bucket in
                BarMark(
                    x: .value("Período", Self.label(bucket.start, format)),
                    y: .value("Gasto", Self.double(bucket.spent))
                )
                .cornerRadius(6)
                .foregroundStyle(LinearGradient(colors: [Self.purple, Self.blue], startPoint: .top, endPoint: .bottom))
                .opacity(bucket.id == buckets.last?.id ? 1 : 0.5)
            }
            .chartXAxis {
                AxisMarks { AxisValueLabel() }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(amount, format: .currency(code: "BRL").precision(.fractionLength(0)))
                        }
                    }
                }
            }
            .frame(height: 170)
            .animation(.easeInOut, value: period)
        }
        .padding(20)
        .background(Self.card, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Formatting

    private static func money(_ value: Decimal) -> String {
        value.formatted(.currency(code: "BRL").locale(Locale(identifier: "pt_BR")))
    }

    private static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    private static func label(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.timeZone = SpendingSummary.calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
