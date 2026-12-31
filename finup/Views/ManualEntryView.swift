//
//  ManualEntryView.swift
//  finup
//

import SwiftUI
import UIKit

/// What Nova receita / Novo gasto saves to the account.
@MainActor
@Observable
final class ManualEntryForm {
    enum Kind: String, CaseIterable { case expense = "Gasto", income = "Receita" }

    let account: Account?
    /// Born with the form: trying again after a failure never creates two.
    @ObservationIgnored private let id = UUID()
    private(set) var kind: Kind
    var cents = 0
    var note = ""
    var date = Date()
    /// `nil` = the main bank / the first category that fits.
    var bankID: String?
    var categoryID: String?
    private(set) var isSaving = false
    private(set) var error: (any Error)?

    init(account: Account?, kind: Kind) {
        self.account = account
        self.kind = kind
    }

    var isUnavailable: Bool {
        account.map { $0.isActive && ($0.isUnreadable || $0.state == nil) } ?? false
    }

    var selectedBankID: String? {
        guard let state = account?.state else { return nil }
        return state.banks.contains { $0.id == bankID } ? bankID : state.defaultBankID
    }

    /// Only the categories of this kind (or both).
    var categories: [AccountCategory] {
        let wanted: AccountCategory.Kind = kind == .income ? .income : .spending
        return account?.state?.categories.filter { $0.kind == wanted || $0.kind == .both } ?? []
    }

    var selectedCategoryID: String? {
        let fitting = categories
        return fitting.contains { $0.id == categoryID } ? categoryID : fitting.first?.id
    }

    /// The category stays while it fits the new kind.
    func setKind(_ new: Kind) {
        let current = selectedCategoryID
        kind = new
        categoryID = categories.contains { $0.id == current } ? current : nil
    }

    var canSave: Bool {
        cents > 0 && !isSaving && !isUnavailable && selectedBankID != nil && selectedCategoryID != nil
    }

    func save() async -> Bool {
        guard canSave, let account, let bankID = selectedBankID, let categoryID = selectedCategoryID else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            try await account.saveManualEntry(
                id: id, date: FinanceStore.today(now: date), name: note, categoryID: categoryID,
                bankID: bankID, cents: kind == .expense ? -cents : cents)
            return true
        } catch {
            self.error = error
            return false
        }
    }
}

/// Nova receita / Novo gasto.
struct ManualEntryView: View {
    typealias Kind = ManualEntryForm.Kind

    @State private var form: ManualEntryForm
    @State private var showsCalendar = false
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field { case amount, note }
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 56

    init(store: FinanceStore, kind: Kind) {
        _form = State(initialValue: ManualEntryForm(account: store.account, kind: kind))
    }

    private var kind: Kind { form.kind }
    private var color: Color { kind == .income ? Theme.green : Theme.red }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    kindSwitch

                    amount
                    VStack(alignment: .leading, spacing: 8) {
                        label("Descrição").padding(.horizontal, 4)
                        TextField("Descrição", text: $form.note, prompt: Text(kind == .income ? "Ex.: Salário, Projeto, Pix" : "Ex.: Mercado, Uber, Farmácia"))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                            .background(Theme.card, in: .rect(cornerRadius: 14))
                            .focused($focus, equals: .note)
                            .accessibilityLabel("Descrição")
                    }
                    if form.isUnavailable {
                        UnavailableNote(text: AccountStatusView.unreadable)
                            .card(radius: 16, padding: 16)
                    } else if form.account?.isActive == true {
                        categories
                    }
                    details
                    if let account = form.account, let error = form.error {
                        AccountErrorNote(account: account, message: AccountWriteProblem.message(error),
                                         isExpired: error as? AccountError == .expired)
                            .card(radius: 16, padding: 14)
                    }
                    AccountSaveButton(account: form.account, title: kind == .income ? "Salvar receita" : "Salvar gasto",
                                      accent: color, isSaving: form.isSaving, canSave: form.canSave, save: save)
                }
                .padding(16)
                .disabled(form.isSaving)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
            .navigationTitle(kind == .income ? "Nova receita" : "Novo gasto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() }.disabled(form.isSaving) }
                // The number pad has no return key.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { focus = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(form.isSaving)
    }

    private func save() {
        focus = nil
        Task {
            guard await form.save() else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.semibold)).tracking(0.5).textCase(.uppercase).foregroundStyle(Theme.secondary)
    }

    private var kindSwitch: some View {
        HStack(spacing: 3) {
            ForEach(Kind.allCases, id: \.self) { option in
                let selected = kind == option
                let accent = option == .income ? Theme.green : Theme.red
                Button {
                    form.setKind(option)
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? (option == .income ? Theme.green : Theme.redText) : Theme.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? accent.opacity(0.2) : .clear, in: .rect(cornerRadius: 9))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(3)
        .background(Theme.card, in: .rect(cornerRadius: 12))
    }

    private var amount: some View {
        VStack(spacing: 4) {
            label(kind == .income ? "Valor recebido" : "Valor do gasto")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("R$").font(.title2.weight(.semibold)).foregroundStyle(Theme.secondary)
                Text(Self.amountText(form.cents))
                    .font(.system(size: amountSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(form.cents == 0 ? Color(hex: 0x48484A) : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 12)
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(color, lineWidth: 2)
                    .opacity(focus == .amount ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .onTapGesture { focus = .amount }
        .background {
            // Invisible field that drives the system number pad; typed digits shift in as cents.
            TextField("", text: Binding(
                get: { form.cents == 0 ? "" : String(form.cents) },
                set: { form.cents = Self.cents(from: $0, current: form.cents) }
            ))
            .keyboardType(.numberPad)
            .focused($focus, equals: .amount)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Valor: \(ImportFormat.money(Decimal(form.cents) / 100))")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Toque duas vezes para digitar o valor")
        .accessibilityAction { focus = .amount }
    }

    /// Cents typed so far: 4590 → "45,90".
    static func amountText(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(ImportFormat.locale))
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Categoria").padding(.horizontal, 4)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(form.categories) { option in
                        let selected = form.selectedCategoryID == option.id
                        let tint = Color(hexString: option.color)
                        Button { form.categoryID = option.id } label: {
                            VStack(spacing: 6) {
                                Image(systemName: CategorySymbol.name(option.icon))
                                    .font(.title3)
                                    .foregroundStyle(tint)
                                    .frame(width: 52, height: 52)
                                    .background(tint.opacity(selected ? 0.25 : 0.12), in: .rect(cornerRadius: 16))
                                    .overlay {
                                        if selected { RoundedRectangle(cornerRadius: 16).strokeBorder(tint, lineWidth: 2) }
                                    }
                                Text(option.name).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                                    .foregroundStyle(selected ? .white : Theme.secondary)
                            }
                            .frame(minWidth: 72)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.name)
                        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -16)
        }
    }

    private var details: some View {
        let isToday = Calendar.current.isDateInToday(form.date)
        let dateText = Theme.short(form.date, Date.FormatStyle().day().month(.abbreviated))
        return VStack(spacing: 0) {
            Button { withAnimation(.smooth(duration: 0.25)) { showsCalendar.toggle() } } label: {
                HStack {
                    Text("Data")
                    Spacer()
                    Text(isToday ? "Hoje, \(dateText)" : dateText).foregroundStyle(Theme.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.strong)
                        .rotationEffect(.degrees(showsCalendar ? 90 : 0))
                }
                .frame(minHeight: 50)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Data")
            .accessibilityValue(isToday ? "Hoje, \(dateText)" : dateText)
            if showsCalendar {
                DatePicker("Data", selection: $form.date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
            }
            Theme.separator.frame(height: 1)
            if let account = form.account, account.isActive, account.state != nil {
                AdaptiveRow(spacing: 4) {
                    Text("Banco").frame(maxWidth: .infinity, alignment: .leading)
                    AccountBankPicker(account: account, selection: Binding(
                        get: { form.selectedBankID }, set: { form.bankID = $0 }))
                        .labelsHidden()
                        .frame(minHeight: 44)
                }
                .frame(minHeight: 50)
            } else if !form.isUnavailable {
                UnavailableNote(text: "Banco e categoria aparecem depois de entrar na conta.")
                    .frame(minHeight: 50)
            }
        }
        .padding(.horizontal, 16)
        .background(Theme.card, in: .rect(cornerRadius: 16))
    }

    /// Number-pad text read as cents ("4590" → 4590), capped below R$ 10 milhões.
    /// Non-digits (from paste) are dropped; past the cap the current value is kept.
    static func cents(from text: String, current: Int) -> Int {
        let digits = text.filter(\.isASCII).filter(\.isWholeNumber)
        guard digits.count <= 9 else { return current }
        return Int(digits) ?? 0
    }
}
