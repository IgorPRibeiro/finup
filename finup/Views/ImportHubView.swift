//
//  ImportHubView.swift
//  finup
//

import SwiftUI

/// Importar: starts the OFX/CSV/PDF flow and shows what earlier imports saved.
/// File name and skipped duplicates are not stored, so they are not shown.
struct ImportHubView: View {
    let store: FinanceStore
    let onImport: () -> Void
    let showLedger: () -> Void

    var body: some View {
        let batches = store.batches
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Importar extrato").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("Traga os lançamentos do seu banco. Nada é salvo antes da sua revisão.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 4)

                dropZone
                steps

                // Both sections come from Core Data, which the account screens do not show.
                if store.usesAccount {
                    UnavailableNote(text: "O que você importar vai para a sua conta e também aparece no site.")
                } else {
                    Text("Resumo da última importação").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    if let last = batches.first {
                        summary(last)
                    } else {
                        Text("Nenhuma importação ainda.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                            .card(radius: 20)
                    }

                    if batches.count > 1 {
                        Text("Histórico").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(Array(batches.dropFirst().enumerated()), id: \.element.id) { index, batch in
                                historyRow(batch)
                                    .overlay(alignment: .top) {
                                        if index > 0 { Theme.separator.frame(height: 1) }
                                    }
                            }
                        }
                        .padding(.horizontal, 16)
                        .background(Theme.card, in: .rect(cornerRadius: 20))
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var dropZone: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.and.arrow.down")
                .font(.title2.weight(.semibold))
                .frame(width: 64, height: 64)
                .background(Theme.card, in: .circle)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Envie o extrato do seu banco").font(.headline)
                Text("Formatos aceitos").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 8) {
                chip("OFX")
                chip("CSV")
                chip("PDF")
            }
            Text("Em PDF, por enquanto, só a fatura do cartão Itaú.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            Button("Selecionar arquivo", action: onImport)
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color(hex: 0x48484A), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(Theme.tertiary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.card, in: .rect(cornerRadius: 8))
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(["Exporte o extrato no app do seu banco", "Selecione o arquivo aqui no Finup", "Revise os lançamentos e confirme"].enumerated()), id: \.offset) { index, text in
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.subheadline.bold())
                        .frame(width: 28, height: 28)
                        .background(Theme.raised, in: .circle)
                        .accessibilityHidden(true)
                    Text(text).font(.subheadline)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) {
                    if index > 0 { Theme.separator.frame(height: 1).padding(.leading, 40) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Passo \(index + 1): \(text)")
            }
        }
        .card(radius: 20, padding: 16)
    }

    private func summary(_ batch: ImportBatch) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text")
                    .font(.title3)
                    .foregroundStyle(Color(hex: 0x64B5FF))
                    .frame(width: 44, height: 44)
                    .background(Theme.blue.opacity(0.18), in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(batch.source).font(.body.weight(.semibold)).lineLimit(1)
                    Text("\(Self.importedAt(batch.importedAt)) · \(Self.range(batch))")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 4)
                Text("Concluído")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.green.opacity(0.16), in: .capsule)
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: 1) {
                stat("Lançamentos", "\(batch.count)", .white)
                AdaptiveRow(spacing: 1) {
                    stat("Entradas", Theme.signed(batch.credits), Theme.green)
                    stat("Saídas", Theme.signed(-batch.debits), Theme.redText)
                }
            }
            .clipShape(.rect(cornerRadius: 14))

            Button("Ver no extrato", action: showLedger)
                .buttonStyle(SecondaryButtonStyle())
        }
        .card()
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(Theme.tertiary)
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised)
        .accessibilityElement(children: .combine)
    }

    private func historyRow(_ batch: ImportBatch) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(batch.source).font(.body.weight(.medium)).lineLimit(1)
            Text("\(Self.importedAt(batch.importedAt)) · \(Self.range(batch)) · \(batch.count) lançamentos")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// When the import happened, in the user's time zone.
    static func importedAt(_ date: Date) -> String {
        Theme.short(date, Date.FormatStyle().day().month(.abbreviated)) + ", "
            + date.formatted(.dateTime.hour().minute().locale(ImportFormat.locale))
    }

    /// Statement days covered: "1 a 14 nov".
    static func range(_ batch: ImportBatch) -> String {
        let start = Theme.short(batch.firstDay, Theme.utcStyle.day())
        let end = Theme.short(batch.lastDay, Theme.utcStyle.day().month(.abbreviated))
        return batch.firstDay == batch.lastDay ? end : "\(start) a \(end)"
    }
}
