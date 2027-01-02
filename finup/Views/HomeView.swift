//
//  HomeView.swift
//  finup
//

import SwiftUI

/// Início: month balance, daily limit, spending chart and the latest
/// movements, from the account or else from the local store.
struct HomeView: View {
    let store: FinanceStore
    let open: (Route) -> Void
    let showLedger: () -> Void
    let openVoice: () -> Void
    let openAccount: () -> Void
    let openUpload: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if store.loadFailed {
                    UnavailableNote(text: "Os dados ainda não estão disponíveis. Desbloqueie o aparelho e abra o app de novo.")
                        .card()
                }
                if let account = store.account, store.usesAccount {
                    AccountStatusView(account: account)
                    if account.state != nil {
                        if store.localOnlyCount > 0 {
                            Button(action: openUpload) {
                                HStack {
                                    UnavailableNote(text: AccountView.localOnly(store.localOnlyCount))
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(Theme.secondary)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .card(radius: 18, padding: 16)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Abre o envio para a conta")
                        }
                        cards
                    }
                } else {
                    cards
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .contentMargins(.bottom, 120, for: .scrollContent)
        .background(Theme.background)
        .refreshable { await store.refresh() }
    }

    @ViewBuilder private var cards: some View {
        BalanceCard(balance: SpendingSummary.monthBalance(store.points, containing: store.reference))
        if let state = store.account?.state, store.usesAccount {
            accountLimitCard(FinanceStore.money(state.settings.dailyLimitCents))
            shoppingCard(missing: state.shopping.count { !$0.done })
            balancesCard
        } else {
            limitCard
        }
        SpendingCard(store: store, showLedger: showLedger)
        recent
    }

    private func accountLimitCard(_ limit: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Limite diário").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                LinkButton(limit > 0 ? "Ajustar" : "Definir") { open(.dailyLimit) }
            }
            if limit > 0 {
                let spent = store.spentToday
                let status = DailyLimitView.status(spent: spent, limit: limit)
                let percent = (max(0, spent) / limit as NSDecimalNumber).doubleValue
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(spent > limit ? "Passou do limite hoje" : "Ainda pode gastar hoje")
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                        Text(ImportFormat.money(abs(limit - spent)))
                            .font(.title.bold().monospacedDigit())
                    }
                    LimitBar(fraction: status.fraction, color: status.color)
                    Text("\(ImportFormat.money(spent)) de \(ImportFormat.money(limit)) gastos hoje (\(percent.formatted(.percent.precision(.fractionLength(0)).locale(ImportFormat.locale))))")
                        .font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondary)
                }
                .accessibilityElement(children: .combine)
            } else {
                Text("Defina um valor para acompanhar o gasto do dia.")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
        .card()
    }

    private func shoppingCard(missing: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Lista de compras").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                LinkButton("Abrir") { open(.shopping) }
            }
            Text(missing == 0 ? "Nada na lista" : missing == 1 ? "Falta 1 item" : "Faltam \(missing) itens")
                .font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .card()
    }

    private var balancesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saldo nos bancos").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            BankBalanceList(balances: store.balances)
        }
        .card()
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(ImportFormat.locale)).uppercased())
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                Text(ImportFormat.month(store.reference).components(separatedBy: " ").first ?? "")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            Button(action: openVoice) {
                Image(systemName: "mic.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Adicionar por voz")
            Button(action: openAccount) {
                Image(systemName: "person.crop.circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Conta")
        }
        .padding(.horizontal, 4)
        .padding(.top, 16)
    }

    private var limitCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Limite diário").font(.title3.bold())
                Spacer()
                LinkButton("Ajustar") { open(.dailyLimit) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Gasto hoje").font(.subheadline).foregroundStyle(Theme.secondary)
                Text(ImportFormat.money(store.spentToday))
                    .font(.title.bold().monospacedDigit())
            }
            .accessibilityElement(children: .combine)
            UnavailableNote(text: "O limite diário fica na conta do Finup Web.")
            LinkButton("Entrar", action: openAccount)
        }
        .card()
    }

    @ViewBuilder private var recent: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text("Últimos lançamentos").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                LinkButton("Ver tudo", action: showLedger)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Últimos lançamentos").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                LinkButton("Ver tudo", action: showLedger)
            }
        }
        .padding(.horizontal, 4)

        if store.movements.isEmpty {
            Text(store.usesAccount ? "Nenhum lançamento na conta ainda."
                 : "Nada por aqui ainda. Toque em + e escolha Importar para trazer o extrato do seu banco.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
                .card(radius: 20)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(store.movements.prefix(4).enumerated()), id: \.element.id) { index, movement in
                    MovementRow(movement: movement, meta: "\(movement.bankName) · \(Self.relativeDay(movement.date))")
                        .overlay(alignment: .top) {
                            if index > 0 { Theme.separator.frame(height: 1).padding(.leading, 52) }
                        }
                }
            }
            .padding(.horizontal, 16)
            .background(Theme.card, in: .rect(cornerRadius: 20))
        }
    }

    /// "Hoje", "Ontem" or "12 nov".
    static func relativeDay(_ day: Date) -> String {
        let today = FinanceStore.today()
        if day == today { return "Hoje" }
        if SpendingSummary.calendar.date(byAdding: .day, value: 1, to: day) == today { return "Ontem" }
        return Theme.short(day, Theme.utcStyle.day().month(.abbreviated))
    }
}

// MARK: - Balance

struct BalanceCard: View {
    let balance: MonthBalance
    var title = "Saldo do mês"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.subheadline).foregroundStyle(Theme.secondary)
                BigAmount(value: balance.leftover)
            }
            .accessibilityElement(children: .combine)
            AdaptiveRow {
                tile("Receitas", "arrow.up", Theme.green, Theme.green, balance.income)
                tile("Gastos", "arrow.down", Theme.red, Theme.redText, balance.spent)
            }
        }
        .card()
    }

    private func tile(_ title: String, _ symbol: String, _ tint: Color, _ text: Color, _ value: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(tint)
                    .frame(width: 20, height: 20)
                    .background(tint.opacity(0.18), in: .circle)
                    .accessibilityHidden(true)
                Text(title).font(.footnote).foregroundStyle(Theme.tertiary)
            }
            Text(ImportFormat.money(value))
                .font(.headline.monospacedDigit())
                .foregroundStyle(text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// "R$ 3.211" with the cents dimmed, as in the design.
struct BigAmount: View {
    let value: Decimal
    /// 44pt on Início, 38pt on Extrato (design), scaled with Dynamic Type.
    @ScaledMetric private var size: CGFloat

    init(value: Decimal, size: CGFloat = 44) {
        self.value = value
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    var body: some View {
        let text = ImportFormat.money(value)
        let parts = text.split(separator: ",", maxSplits: 1)
        let cents = parts.count == 2 ? Text(",\(parts[1])").foregroundStyle(Theme.secondary) : Text("")
        Text("\(String(parts.first ?? ""))\(cents)")
            .font(.system(size: size, weight: .bold).monospacedDigit())
            .tracking(-size * 0.03)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel(text)
    }
}

// MARK: - Spending chart

struct SpendingCard: View {
    let store: FinanceStore
    let showLedger: () -> Void
    @State private var period: SpendingPeriod = .day
    /// Chart grows with Dynamic Type; axis labels are capped so they never overlap.
    @ScaledMetric(relativeTo: .caption) private var chartHeight: CGFloat = 172

    var body: some View {
        let buckets = SpendingSummary.buckets(store.points, period: period, endingAt: store.reference)
        let total = buckets.reduce(Decimal(0)) { $0 + $1.spent }
        let peak = buckets.map(\.spent).max() ?? 0

        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Gastos").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                LinkButton("Detalhes", action: showLedger)
            }
            Picker("Período", selection: $period) {
                ForEach(SpendingPeriod.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 2) {
                Text(caption).font(.footnote).foregroundStyle(Theme.secondary)
                Text(ImportFormat.money(total)).font(.title.bold().monospacedDigit())
                Text("Média de \(ImportFormat.money(total / Decimal(max(buckets.count, 1)))) por \(unit)")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            .accessibilityElement(children: .combine)

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                    bar(bucket, isLast: index == buckets.count - 1, peak: peak)
                }
            }
            .frame(height: min(chartHeight, 260))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .card()
    }

    private func bar(_ bucket: SpendingBucket, isLast: Bool, peak: Decimal) -> some View {
        // Refunds can leave a period negative: no bar, never a negative height.
        let ratio = peak > 0 ? max(0, (bucket.spent / peak as NSDecimalNumber).doubleValue) : 0
        return VStack(spacing: 8) {
            Text(isLast ? Self.compact(bucket.spent) : " ")
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
            RoundedRectangle(cornerRadius: 8)
                .fill(isLast ? Theme.red : (bucket.spent == peak && peak > 0 ? Theme.strong : Theme.muted))
                .frame(maxWidth: 30)
                .frame(height: max(4, (min(chartHeight, 260) - 62) * ratio))
            Text(label(bucket.start))
                .font(.caption)
                .fontWeight(isLast ? .semibold : .regular)
                .foregroundStyle(isLast ? .white : Theme.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label(bucket.start)): \(ImportFormat.money(bucket.spent))")
    }

    private var caption: String {
        switch period {
        case .day: "Últimos 7 dias"
        case .week: "Últimas 6 semanas"
        case .month: "Últimos 6 meses"
        }
    }

    private var unit: String {
        switch period {
        case .day: "dia"
        case .week: "semana"
        case .month: "mês"
        }
    }

    private func label(_ start: Date) -> String {
        switch period {
        case .day: Theme.short(start, Theme.utcStyle.weekday(.abbreviated))
        case .week: Theme.short(start, Theme.utcStyle.day().month(.abbreviated))
        case .month: Theme.short(start, Theme.utcStyle.month(.abbreviated))
        }
    }

    /// "R$ 204" / "R$ 1,9 mil" for the bar label.
    static func compact(_ value: Decimal) -> String {
        let number = (value as NSDecimalNumber).doubleValue
        if number >= 1000 {
            return "R$ " + (number / 1000).formatted(.number.precision(.fractionLength(1)).locale(ImportFormat.locale)) + " mil"
        }
        return "R$ " + number.formatted(.number.precision(.fractionLength(0)).locale(ImportFormat.locale))
    }
}

// MARK: - Movement row

/// Account movements show their category; local ones have none, so the icon
/// only tells income from spending.
struct MovementRow: View {
    let movement: Movement
    let meta: String
    var badge: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isIncome = movement.amount > 0
        let stacked = typeSize.isAccessibilitySize
        HStack(alignment: stacked ? .top : .center, spacing: 12) {
            icon(isIncome)
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 40)
                .background(tint?.opacity(0.16) ?? Theme.raised, in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(movement.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(stacked ? nil : 1)
                HStack(spacing: 6) {
                    Text(meta).lineLimit(stacked ? nil : 1)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .fixedSize(horizontal: !stacked, vertical: false)
                            .foregroundStyle(Color(hex: 0x64B5FF))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.blue.opacity(0.18), in: .rect(cornerRadius: 6))
                    }
                }
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                if stacked { amountText(isIncome) }
            }
            if !stacked {
                Spacer(minLength: 8)
                amountText(isIncome)
            }
        }
        .padding(.vertical, 12)
        .frame(minHeight: 68)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(movement.title), \(isIncome ? "entrada" : "saída") de \(ImportFormat.money(abs(movement.amount))), \(spokenCategory)\(meta)\(badge.map { ", \($0)" } ?? "")")
    }

    /// The category's color, else green in and red out; `nil` (grey) for money
    /// that only changed accounts.
    private var tint: Color? {
        if let category = movement.category { return Color(hexString: category.color) }
        if movement.amount > 0 { return Theme.green }
        return movement.isTransfer ? nil : Theme.redText
    }

    private var spokenCategory: String {
        guard let name = movement.category?.name, !meta.contains(name) else { return "" }
        return name + ", "
    }

    private func icon(_ isIncome: Bool) -> some View {
        Image(systemName: movement.category.map { CategorySymbol.name($0.icon) } ?? (isIncome ? "arrow.down.left" : "arrow.up.right"))
            .foregroundStyle(tint ?? Theme.tertiary)
    }

    private func amountText(_ isIncome: Bool) -> some View {
        Text(Theme.signed(movement.amount))
            .font(.body.weight(.semibold).monospacedDigit())
            .foregroundStyle(isIncome ? Theme.green : .white)
    }
}
