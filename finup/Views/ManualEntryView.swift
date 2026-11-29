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

    @State var kind: Kind
    @State private var cents = 0
    @State private var note = ""
    @State private var category: String?
    @State private var date = Date()
    @State private var repeats = false
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field { case amount, note }
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 56

    private var color: Color { kind == .income ? Theme.green : Theme.red }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Tipo", selection: $kind) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    amount
                    VStack(alignment: .leading, spacing: 8) {
                        label("Descrição")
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
                            .buttonStyle(PrimaryButtonStyle())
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
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
    }

    private var amount: some View {
        VStack(spacing: 4) {
            label(kind == .income ? "Valor recebido" : "Valor do gasto")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("R$").font(.title2.weight(.semibold)).foregroundStyle(Theme.secondary)
                Text(Self.amountText(cents))
                    .font(.system(size: amountSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(cents == 0 ? Theme.secondary : .white)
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
        let options = kind == .income
            ? [("Salário", "briefcase"), ("Freelance", "laptopcomputer"), ("Investimentos", "chart.line.uptrend.xyaxis"), ("Reembolso", "arrow.uturn.backward"), ("Presente", "gift"), ("Outros", "ellipsis")]
            : [("Alimentação", "cart"), ("Transporte", "car"), ("Moradia", "house"), ("Contas", "bolt"), ("Saúde", "heart"), ("Lazer", "film"), ("Compras", "bag"), ("Outros", "ellipsis")]
        return VStack(alignment: .leading, spacing: 8) {
            label("Categoria")
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.0) { name, symbol in
                        let selected = category == name
                        Button { category = selected ? nil : name } label: {
                            VStack(spacing: 6) {
                                Image(systemName: symbol)
                                    .font(.title3)
                                    .foregroundStyle(selected ? .black : .white)
                                    .frame(width: 52, height: 52)
                                    .background(selected ? color : Theme.card, in: .rect(cornerRadius: 16))
                                Text(name).font(.caption.weight(.semibold)).lineLimit(1)
                            }
                            .frame(width: 76)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var details: some View {
        VStack(spacing: 0) {
            DatePicker("Data", selection: $date, displayedComponents: .date)
                .frame(minHeight: 50)
            Theme.separator.frame(height: 1)
            Toggle("Repetir todo mês", isOn: $repeats)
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
