//
//  DailyLimitView.swift
//  finup
//

import SwiftUI

/// Limite diário. ponytail: saving is not wired yet (#21), so the value lives in
/// this screen (starting at the account's) and "Salvar" is disabled.
struct DailyLimitView: View {
    let store: FinanceStore
    @State private var limit: Int
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 60

    private static let step = 10
    private static let presets = [50, 100, 150, 200, 250]

    init(store: FinanceStore) {
        self.store = store
        let cents = store.usesAccount ? store.account?.state?.settings.dailyLimitCents ?? 0 : 0
        _limit = State(initialValue: cents > 0 ? (cents + 50) / 100 : 100)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 12) {
                    Text("Quanto você quer gastar por dia")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                    HStack {
                        stepButton("minus", "Diminuir R$ 10", delta: -Self.step)
                        Spacer(minLength: 8)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("R$").font(.title2.weight(.semibold)).foregroundStyle(Theme.secondary)
                            Text("\(limit)")
                                .font(.system(size: amountSize, weight: .bold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .contentTransition(.numericText())
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Limite: \(ImportFormat.money(Decimal(limit)))")
                        Spacer(minLength: 8)
                        stepButton("plus", "Aumentar R$ 10", delta: Self.step)
                    }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    ForEach(Self.presets, id: \.self) { value in
                        let selected = value == limit
                        Button("\(value)") { withAnimation(.snappy) { limit = value } }
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(selected ? .black : .white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(selected ? .white : Theme.card, in: .capsule)
                            .buttonStyle(.plain)
                            .accessibilityLabel(ImportFormat.money(Decimal(value)))
                            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                    }
                }

                today

                VStack(spacing: 10) {
                    Button("Salvar limite") {}
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(true)
                    UnavailableNote(text: "O limite diário ainda não é salvo nesta versão.")
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Limite diário")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stepButton(_ symbol: String, _ label: String, delta: Int) -> some View {
        Button {
            withAnimation(.snappy) { limit = max(Self.step, limit + delta) }
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(width: 52, height: 52)
                .background(Theme.card, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var today: some View {
        let spent = store.spentToday
        let status = Self.status(spent: spent, limit: Decimal(limit))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Gasto hoje").foregroundStyle(Theme.secondary)
                Spacer()
                Text(ImportFormat.money(spent)).fontWeight(.semibold).monospacedDigit()
            }
            .font(.subheadline)
            LimitBar(fraction: status.fraction, color: status.color)
            Text(status.text).font(.subheadline.weight(.semibold))
        }
        .card(radius: 20)
        .accessibilityElement(children: .combine)
    }

    /// Progress of today's spending against the limit being edited.
    static func status(spent: Decimal, limit: Decimal) -> (text: String, fraction: Double, color: Color) {
        let ratio = limit > 0 ? (spent / limit as NSDecimalNumber).doubleValue : 1
        if spent > limit {
            return ("Com esse limite, hoje você já passou \(ImportFormat.money(spent - limit))", 1, Theme.red)
        }
        return ("Com esse limite, restam \(ImportFormat.money(limit - spent)) hoje", min(max(ratio, 0), 1), ratio >= 0.8 ? Theme.orange : Theme.green)
    }
}

/// Progress bar of the daily limit; the text next to it says the numbers.
struct LimitBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Theme.raised)
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: proxy.size.width * fraction)
                }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}
