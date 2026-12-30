//
//  LocalUploadView.swift
//  finup
//

import SwiftUI

/// Sends to the account what is only on this iPhone, after a review.
struct LocalUploadView: View {
    @State private var model: LocalUploadModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    init(store: FinanceStore, account: Account) {
        _model = State(initialValue: LocalUploadModel(account: account, context: store.context, defaults: store.defaults,
                                                      onMarked: { store.reload() }))
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
                .navigationTitle("Enviar para a conta")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Fechar") { dismiss() }.disabled(model.isSending)
                    }
                }
        }
        .interactiveDismissDisabled(model.isSending)
        .preferredColorScheme(.dark)
        .task { await model.load() }
        .task(id: model.inputs) { await model.replan() }
        .onChange(of: model.sent) { _, sent in
            if model.isSending { announce("Enviados \(sent) de \(model.total)") }
        }
        .onChange(of: model.outcome) { _, outcome in
            if let outcome { announce(Self.lines(outcome).joined(separator: " ")) }
        }
    }

    @ViewBuilder private var content: some View {
        if model.isSending {
            sending
        } else if let outcome = model.outcome {
            message(Self.lines(outcome), symbol: outcome.refused == 0 ? "checkmark.circle" : "exclamationmark.triangle")
        } else if model.readFailed || model.account.isUnreadable {
            message([AccountStatusView.unreadable], symbol: "lock")
        } else if model.account.state == nil {
            AccountStatusView(account: model.account).padding(16)
        } else if model.rows?.isEmpty == true {
            message(["Não há lançamentos neste iPhone."], symbol: "iphone")
        } else if let preview = model.preview {
            if preview.plan.transactions.isEmpty && !model.isPlanning && preview.plan.existing.isEmpty == false {
                message(["Tudo o que está neste iPhone já está na conta."] + Self.incomplete(preview.plan.incomplete),
                        symbol: "checkmark.circle")
            } else {
                review(preview)
            }
        } else {
            ProgressView("Calculando…")
        }
    }

    // MARK: - Review

    private func review(_ preview: LocalUploadModel.Preview) -> some View {
        List {
            Section {
                Text("Os lançamentos vão para a sua conta e aparecem no site. Nada é apagado do iPhone.")
                if model.isPlanning {
                    ProgressView("Calculando…").frame(maxWidth: .infinity, minHeight: 44)
                }
                ForEach(Self.incomplete(preview.plan.incomplete), id: \.self) { warning($0) }
            }
            .listRowBackground(Theme.card)

            ForEach(preview.origins) { originSection($0, preview.plan) }

            if !preview.plan.changedMonths.isEmpty {
                Section("Meses em que o total muda") {
                    ForEach(preview.plan.changedMonths, id: \.month) { change in
                        VStack(alignment: .leading, spacing: 8) {
                            warning(Self.month(change.month))
                            totals("No iPhone", change.phone)
                            totals("Na conta", change.account)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .listRowBackground(Theme.card)
            }

            if !preview.plan.totals.isEmpty {
                Section("O que vai, por mês") {
                    ForEach(preview.plan.totals.keys.sorted(by: >), id: \.self) { month in
                        totals(Self.month(month), preview.plan.totals[month]!)
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { footer(preview.plan.transactions.count) }
    }

    private func originSection(_ origin: LocalUpload.OriginSummary, _ plan: LocalUpload.Plan) -> some View {
        let banks = model.account.state?.banks ?? []
        let target = model.target(origin)
        // The bank this origin would create, if it does not exist yet.
        let new = origin.newBank.flatMap { bank in banks.contains { $0.id == bank.id } ? nil : bank }
        let (selected, type): (String, AccountBank.Kind?) = switch target {
        case let .existing(id): (id, banks.first { $0.id == id }?.type)
        case let .new(bank): (bank.id, bank.type)
        }
        return Section(origin.title) {
            Picker("Banco na conta", selection: Binding(get: { selected }, set: { id in
                model.mapping[origin.origin] = if let new, id == new.id { .new(new) } else { .existing(id) }
            })) {
                ForEach(banks) { Text($0.name).tag($0.id) }
                if let new { Text("Criar “\(new.name)”").tag(new.id) }
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            Text("\(Self.new(plan.added[origin.origin] ?? 0)) · \(plan.existing[origin.origin] ?? 0) já na conta")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
            if case let .account(_, _, isCard) = origin.origin, let type, isCard != (type == .card) {
                warning(isCard ? "É um cartão, mas o banco escolhido não é cartão de crédito."
                    : "Não é um cartão, mas o banco escolhido é cartão de crédito.")
            }
        }
        .listRowBackground(Theme.card)
    }

    private func footer(_ count: Int) -> some View {
        VStack(spacing: 8) {
            if let failure = model.failure {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Self.stopped(model.sentBefore))
                        .font(.subheadline)
                    AccountErrorNote(account: model.account, message: AccountWriteProblem.message(failure),
                                     isExpired: failure as? AccountError == .expired, retry: "continuar o envio")
                }
                .card(radius: 16, padding: 14)
            }
            if count > 0 {
                ImportPrimaryButton(title: model.failure == nil ? "Enviar \(Self.count(count))" : "Continuar envio",
                                    isEnabled: !model.isPlanning) { confirming = true }
                    .confirmationDialog("Enviar \(Self.count(count)) para a conta?", isPresented: $confirming,
                                        titleVisibility: .visible) {
                        Button("Enviar") { Task { await model.send() } }
                    } message: {
                        Text("Eles aparecem no site. Nada é apagado do iPhone.")
                    }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Sending and result

    private var sending: some View {
        VStack(spacing: 16) {
            ProgressView(value: Double(model.sent), total: Double(max(model.total, 1))) {
                Text("Enviando \(model.sent) de \(model.total)").font(.headline).monospacedDigit()
            }
            .accessibilityValue("\(model.sent) de \(model.total)")
            Text("Deixe o app aberto até terminar.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
        }
        .padding(32)
    }

    private func message(_ lines: [String], symbol: String) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: symbol).font(.largeTitle).accessibilityHidden(true)
                ForEach(lines, id: \.self) { Text($0).multilineTextAlignment(.center) }
            }
            .frame(maxWidth: .infinity)
            .padding(32)
        }
    }

    // MARK: - Pieces

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Theme.orange)
    }

    private func totals(_ title: String, _ value: LocalUpload.Totals) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).fontWeight(.semibold)
            amount("Entradas", value.income)
            amount("Saídas", -value.spent)
        }
        .accessibilityElement(children: .combine)
    }

    private func amount(_ title: String, _ cents: Int) -> some View {
        AdaptiveRow(spacing: 4) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Text(cents == 0 ? ImportFormat.money(0) : Theme.signed(FinanceStore.money(cents))).monospacedDigit()
        }
        .font(.subheadline)
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    static func count(_ count: Int) -> String { count == 1 ? "1 lançamento" : "\(count) lançamentos" }

    private static func stopped(_ sent: Int) -> String {
        guard sent > 0 else { return "Nada foi enviado ainda." }
        return "\(Self.count(sent)) já \(sent == 1 ? "foi" : "foram") para a conta. Dá para continuar de onde parou, sem duplicar."
    }

    private static func new(_ count: Int) -> String { count == 1 ? "1 novo" : "\(count) novos" }

    private static func incomplete(_ count: Int) -> [String] {
        switch count {
        case 0: []
        case 1: ["1 lançamento não pode ser enviado porque faltam dados. Ele continua no iPhone."]
        default: ["\(count) lançamentos não podem ser enviados porque faltam dados. Eles continuam no iPhone."]
        }
    }

    private static func lines(_ outcome: LocalUploadModel.Outcome) -> [String] {
        var lines = ["Enviados: \(Self.count(outcome.sent))."]
        if outcome.alreadyThere > 0 { lines.append("Já estavam na conta: \(Self.count(outcome.alreadyThere)).") }
        if outcome.refused > 0 {
            lines.append("Recusados pelo servidor: \(Self.count(outcome.refused)). Continuam só no iPhone.")
        }
        lines += incomplete(outcome.incomplete)
        lines.append("Os lançamentos continuam guardados no iPhone.")
        return lines
    }

    /// "2026-11" as "Novembro de 2026".
    private static func month(_ text: String) -> String {
        (try? Date(text + "-01", strategy: .iso8601.year().month().day())).map(ImportFormat.month) ?? text
    }
}
