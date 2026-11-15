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
    @Environment(\.dismiss) private var dismiss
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
                    }
                    categories
                    details
                    keypad
                    VStack(spacing: 10) {
                        Button(kind == .income ? "Salvar receita" : "Salvar gasto") {}
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(true)
                        UnavailableNote(text: "O lançamento manual ainda não é salvo nesta versão. Por enquanto, importe o extrato do banco.")
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(kind == .income ? "Nova receita" : "Novo gasto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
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
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Valor: \(ImportFormat.money(Decimal(cents) / 100))")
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

    private var keypad: some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "00", "0", "del"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(keys, id: \.self) { key in
                Button {
                    cents = Self.press(key, on: cents)
                } label: {
                    Group {
                        if key == "del" { Image(systemName: "delete.left") } else { Text(key) }
                    }
                    .font(.title2.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.card, in: .rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(key == "del" ? "Apagar" : key)
            }
        }
    }

    /// Keypad input in cents, capped below R$ 10 milhões.
    static func press(_ key: String, on cents: Int) -> Int {
        if key == "del" { return cents / 10 }
        let digits = key == "00" ? 100 : 10
        let next = cents * digits + (Int(key) ?? 0)
        return next < 1_000_000_000 ? next : cents
    }
}

/// Por voz. UI only: speech recognition does not exist yet.
struct VoiceEntryView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                Image(systemName: "mic.slash")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 76, height: 76)
                    .background(Theme.card, in: .circle)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Lançar por voz").font(.title.bold())
                    Text("Ainda não disponível. Quando existir, você poderá dizer, por exemplo, “gastei 45 reais de Uber”, e o Finup vai pedir sua confirmação antes de salvar.")
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                Spacer()
                Button("Fechar") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .padding(16)
            .background(Theme.background)
            .navigationTitle("Por voz")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}
