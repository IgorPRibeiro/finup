//
//  StatementImportView.swift
//  finup
//

import SwiftUI

/// Import sheet hosted by `StatementImportCoordinator`.
struct StatementImportView: View {
    @Bindable var flow: StatementImportFlow

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Importar extrato")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !flow.isWorking && !isDone {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancelar") { flow.onExit(.close) }
                        }
                    }
                }
                .animation(.smooth(duration: 0.25), value: phaseKey)
                .sensoryFeedback(trigger: phaseKey) { _, new in
                    new == Self.donePhase ? .success : new == Self.failedPhase ? .error : nil
                }
                .onChange(of: phaseKey) { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        }
        .interactiveDismissDisabled(flow.isWorking)
        .preferredColorScheme(.dark)
        .tint(Theme.blue)
        .environment(\.locale, ImportFormat.locale)
    }

    @ViewBuilder private var content: some View {
        switch flow.phase {
        case .working(let stage):
            ImportProgressView(stage: stage)
        case .form:
            if let account = flow.account {
                AccountImportForm(flow: flow, account: account)
            } else {
                StatementAccountForm(flow: flow)
            }
        case .review(let preview):
            StatementReviewView(flow: flow, preview: preview)
        case .accountReview(let review):
            AccountReviewView(flow: flow, review: review)
        case .failed(let error):
            ImportErrorView(flow: flow, error: error)
        case .done(let count):
            ContentUnavailableView {
                Label {
                    Text("Importação concluída")
                } icon: {
                    Image(systemName: "checkmark.circle").foregroundStyle(Theme.green)
                }
            } description: {
                if count == 0 && flow.account != nil {
                    Text("Tudo isso já estava na conta.")
                } else {
                    Text(count == 1 ? "1 lançamento salvo." : "\(count) lançamentos salvos.")
                }
            } actions: {
                ImportPrimaryButton(title: "Concluir") { flow.onExit(.close) }
            }
        }
    }

    private var isDone: Bool {
        if case .done = flow.phase { return true }
        return false
    }

    /// Animates phase changes only, not every progress tick.
    private var phaseKey: Int {
        switch flow.phase {
        case .working: 0
        case .form: 1
        case .review, .accountReview: 2
        case .failed: Self.failedPhase
        case .done: Self.donePhase
        }
    }

    private static let failedPhase = 3
    private static let donePhase = 4
}

// MARK: - Progress

private struct ImportProgressView: View {
    let stage: ImportStage

    var body: some View {
        VStack(spacing: 16) {
            if case .saving(let fraction) = stage {
                ProgressView(value: fraction)
                    .frame(maxWidth: 240)
            } else {
                ProgressView()
                    .controlSize(.large)
            }
            Text(title)
                .font(.headline)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(fractionText)
        .animation(.smooth(duration: 0.2), value: title)
    }

    private var fractionText: String {
        guard case .saving(let fraction) = stage else { return "" }
        return fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    private var title: String {
        switch stage {
        case .reading: "Lendo o arquivo…"
        case .parsing: "Interpretando lançamentos…"
        case .checkingDuplicates: "Procurando duplicados…"
        case .saving: "Salvando…"
        case .sending: "Salvando na conta…"
        }
    }
}

// MARK: - Errors

/// Messages come from `StatementImportCoordinator.describe` (line numbers
/// only, never file contents). The store error offers a retry, never deletion.
private struct ImportErrorView: View {
    let flow: StatementImportFlow
    let error: StatementImportError?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            if error == .storeUnavailable || error == .accountUnavailable {
                ImportPrimaryButton(title: "Tentar de novo") { flow.retryStore() }
            } else {
                ImportPrimaryButton(title: "Escolher outro arquivo") { flow.onExit(.pickAnother) }
            }
        }
    }

    private var message: String {
        let text = error.map(StatementImportCoordinator.describe) ?? StatementImportCoordinator.describe(CancellationError())
        return (error == .storeUnavailable || error == .accountUnavailable) && flow.storeRetryFailed ? text + "\nAinda indisponível." : text
    }

    private var title: String {
        switch error {
        case .storeUnavailable: "Dados bloqueados"
        case .accountUnavailable: "Conta indisponível"
        case .fileTooLarge, .tooManyTransactions: "Arquivo grande demais"
        case .unsupportedFormat, .emptyFile, .unreadableEncoding, .binaryFile, .unsupportedPDF: "Arquivo não reconhecido"
        case .protectedPDF: "PDF com senha"
        case .dateOutOfRange: "Data fora do intervalo"
        case .missingColumns, .invalidRow, .unsupportedCurrency, .multipleAccounts, .noMonth: "Não foi possível ler o extrato"
        case nil: "Algo deu errado"
        }
    }

    private var symbol: String {
        switch error {
        case .storeUnavailable, .accountUnavailable: "lock"
        case .dateOutOfRange: "calendar.badge.exclamationmark"
        case .fileTooLarge, .tooManyTransactions, .unsupportedFormat, .emptyFile, .unreadableEncoding, .binaryFile, .unsupportedPDF: "doc"
        case .protectedPDF: "lock.doc"
        default: "exclamationmark.triangle"
        }
    }
}

// MARK: - Shared

/// Full-width Liquid Glass action; one per screen.
struct ImportPrimaryButton: View {
    let title: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(!isEnabled)
    }
}

enum ImportFormat {
    static let locale = Locale(identifier: "pt_BR")
    /// Statement dates are calendar days stored at UTC midnight.
    static let utc = TimeZone(identifier: "UTC") ?? .gmt

    static func money(_ value: Decimal) -> String {
        value.formatted(.currency(code: "BRL").locale(locale))
    }

    static func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: utc).day(.twoDigits).month(.twoDigits))
    }

    static func spokenDay(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: utc).day().month(.wide))
    }

    static func month(_ date: Date) -> String {
        let text = date.formatted(Date.FormatStyle(locale: locale, timeZone: utc).month(.wide).year())
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
