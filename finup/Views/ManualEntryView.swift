//
//  ManualEntryView.swift
//  finup
//

import SwiftUI

/// Nova receita / Novo gasto. ponytail: UI only; manual movements and
/// categories have no storage yet, so saving is disabled (add a store write
/// with its own dedupe rules before enabling it).
struct ManualEntryView: View {
    enum Kind: String, CaseIterable { case expense = "Gasto", income = "Receita" }

    let store: FinanceStore
    @State var kind: Kind
    @State private var cents = 0
    @State private var note = ""
    @State private var category: String?
    @State private var date = Date()
    @State private var bank = ""
    @State private var showsCalendar = false
    @State private var repeats = false
    @State private var showsBanks = false
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field { case amount, note }
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 56

    private var color: Color { kind == .income ? Theme.green : Theme.red }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    kindSwitch

                    amount
                    VStack(alignment: .leading, spacing: 8) {
                        label("Descrição").padding(.horizontal, 4)
                        TextField("Descrição", text: $note, prompt: Text(kind == .income ? "Ex.: Salário, Projeto, Pix" : "Ex.: Mercado, Uber, Farmácia"))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                            .background(Theme.card, in: .rect(cornerRadius: 14))
                            .focused($focus, equals: .note)
                    }
                    categories
                    details
                    VStack(spacing: 10) {
                        Button(kind == .income ? "Salvar receita" : "Salvar gasto") {}
                            .buttonStyle(PrimaryButtonStyle(accent: color))
                            .disabled(true)
                        UnavailableNote(text: "O lançamento manual ainda não é salvo nesta versão. Por enquanto, importe o extrato do banco.")
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
            .navigationTitle(kind == .income ? "Nova receita" : "Novo gasto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                // The number pad has no return key.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { focus = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsBanks, onDismiss: {
            if !BankList.shared.banks(known: Self.importedBanks(store.movements)).contains(bank) { bank = "" }
        }) { MyBanksView() }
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
                    guard !selected else { return }
                    kind = option
                    category = nil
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
                Text(Self.amountText(cents))
                    .font(.system(size: amountSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(cents == 0 ? Color(hex: 0x48484A) : .white)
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
                get: { cents == 0 ? "" : String(cents) },
                set: { cents = Self.cents(from: $0, current: cents) }
            ))
            .keyboardType(.numberPad)
            .focused($focus, equals: .amount)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Valor: \(ImportFormat.money(Decimal(cents) / 100))")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Toque duas vezes para digitar o valor")
        .accessibilityAction { focus = .amount }
    }

    /// Cents typed so far: 4590 → "45,90".
    static func amountText(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(ImportFormat.locale))
    }

    private var categories: some View {
        let options = Self.categoryOptions(kind)
        let current = category ?? options[0].name
        return VStack(alignment: .leading, spacing: 8) {
            label("Categoria").padding(.horizontal, 4)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.name) { option in
                        let selected = current == option.name
                        let tint = Color(hex: option.hex)
                        Button { category = option.name } label: {
                            VStack(spacing: 6) {
                                Image(systemName: option.symbol)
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
                            .frame(width: 72)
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

    static func categoryOptions(_ kind: Kind) -> [(name: String, symbol: String, hex: UInt32)] {
        kind == .income
            ? [("Salário", "briefcase", 0x30D158), ("Freelance", "laptopcomputer", 0x63E6E2), ("Investimentos", "chart.line.uptrend.xyaxis", 0x0A84FF), ("Presente", "gift", 0xFF375F), ("Reembolso", "arrow.uturn.backward", 0xFFD60A), ("Outros", "ellipsis", 0xAEAEB2)]
            : [("Alimentação", "cart", 0xFF9F0A), ("Transporte", "car", 0x64D2FF), ("Moradia", "house", 0x7D7AFF), ("Contas", "bolt", 0xFFD60A), ("Saúde", "heart", 0xFF6482), ("Lazer", "film", 0xBF5AF2), ("Compras", "bag", 0xD4A373), ("Outros", "ellipsis", 0xAEAEB2)]
    }

    /// Imported banks; voice entries ("Voz") and blanks are not banks.
    static func importedBanks(_ movements: [Movement]) -> [String] {
        movements.filter { !$0.isVoiceEntry && !$0.bankName.isEmpty }.map(\.bankName)
    }

    private var details: some View {
        let isToday = Calendar.current.isDateInToday(date)
        let dateText = Theme.short(date, Date.FormatStyle().day().month(.abbreviated))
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
                DatePicker("Data", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
            }
            Theme.separator.frame(height: 1)
            Menu {
                Picker("Banco", selection: $bank) {
                    ForEach(BankList.shared.banks(known: Self.importedBanks(store.movements)), id: \.self) { Text($0).tag($0) }
                }
                Divider()
                Button("Editar bancos…", systemImage: "pencil") { showsBanks = true }
            } label: {
                HStack {
                    Text("Banco").foregroundStyle(.white)
                    Spacer()
                    Text(bank.isEmpty ? "Selecione" : bank).foregroundStyle(Theme.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.strong)
                }
                .frame(minHeight: 50)
                .contentShape(.rect)
            }
            .accessibilityLabel("Banco")
            .accessibilityValue(bank.isEmpty ? "Selecione" : bank)
            Theme.separator.frame(height: 1)
            Toggle("Repetir todo mês", isOn: $repeats)
                .tint(Theme.green)
                .frame(minHeight: 50)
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
