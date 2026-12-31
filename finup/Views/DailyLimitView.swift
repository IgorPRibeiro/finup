//
//  DailyLimitView.swift
//  finup
//

import SwiftUI
import UIKit

/// Limite diário, kept in the account (`settings.dailyLimitCents`).
struct DailyLimitView: View {
    let store: FinanceStore
    /// Cents chosen here; `nil` follows the account. Owned by the shell, so it
    /// outlives an expired session.
    @Binding var edited: Int?
    @State private var isSaving = false
    @State private var error: (any Error)?
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 60

    private static let step = 1_000
    private static let presets = [50, 100, 150, 200, 250]

    private var saved: Int { store.account?.state?.settings.dailyLimitCents ?? 0 }
    private var limit: Int { edited ?? (saved > 0 ? saved : 10_000) }
    private var isUnavailable: Bool {
        store.account.map { $0.isActive && ($0.isUnreadable || $0.state == nil) } ?? false
    }

    /// "100", or "45,50" when the site's limit has cents.
    static func limitText(_ cents: Int) -> String {
        cents % 100 == 0 ? "\(cents / 100)" : ManualEntryView.amountText(cents)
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
                            Text(Self.limitText(limit))
                                .font(.system(size: amountSize, weight: .bold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .contentTransition(.numericText())
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Limite: \(ImportFormat.money(FinanceStore.money(limit)))")
                        Spacer(minLength: 8)
                        stepButton("plus", "Aumentar R$ 10", delta: Self.step)
                    }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    ForEach(Self.presets, id: \.self) { value in
                        let selected = value * 100 == limit
                        Button("\(value)") { withAnimation(.snappy) { edited = value * 100 } }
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

                if isUnavailable {
                    UnavailableNote(text: AccountStatusView.unreadable)
                }
                if let account = store.account, let error {
                    AccountErrorNote(account: account, message: AccountWriteProblem.message(error),
                                     isExpired: error as? AccountError == .expired)
                        .card(radius: 16, padding: 14)
                }
                VStack(spacing: 10) {
                    AccountSaveButton(account: store.account, title: "Salvar limite", isSaving: isSaving,
                                      canSave: !isUnavailable && limit != saved) { save(limit) }
                    if store.account?.isActive == true && !isUnavailable && saved > 0 {
                        Button("Remover limite") { save(0) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            .padding(16)
            .disabled(isSaving)
        }
        .background(Theme.background)
        .navigationTitle("Limite diário")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isSaving)
    }

    private func save(_ cents: Int) {
        guard !isSaving, let account = store.account else { return }
        edited = limit // a failure keeps what is on screen
        isSaving = true
        error = nil
        Task {
            defer { isSaving = false }
            do {
                try await account.saveDailyLimit(cents)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            } catch {
                self.error = error
            }
        }
    }

    private func stepButton(_ symbol: String, _ label: String, delta: Int) -> some View {
        Button {
            // A site limit below the step is never raised by "−".
            withAnimation(.snappy) { edited = max(min(Self.step, limit), limit + delta) }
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
        let status = Self.status(spent: spent, limit: FinanceStore.money(limit))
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
