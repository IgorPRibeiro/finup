//
//  AccountComponents.swift
//  finup
//
//  Pieces the screens show only for account data.
//

import SwiftUI

/// How fresh the account data on screen is, or why there is none.
struct AccountStatusView: View {
    let account: Account

    static let unreadable = "Os dados ainda não estão disponíveis. Desbloqueie o aparelho e abra o app de novo."

    var body: some View {
        if account.isUnreadable {
            EmptyView() // the screens already show the "unlock the device" note
        } else if let updatedAt = account.updatedAt, account.state != nil {
            if let error = account.refreshError {
                Label("\(error.message) Mostrando os dados atualizados \(Self.when(updatedAt)).", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.orange)
                    .card(radius: 18, padding: 16)
            } else {
                Text("Atualizado \(Self.when(updatedAt))")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 4)
            }
        } else if let error = account.refreshError, !account.isRefreshing {
            VStack(spacing: 12) {
                Text(error.message).font(.subheadline)
                Button("Tentar de novo") { Task { await account.refresh() } }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .card()
        } else {
            ProgressView("Carregando…").frame(maxWidth: .infinity, minHeight: 80)
        }
    }

    /// "às 14:32" today, else "em 29 dez, 14:32".
    static func when(_ date: Date, now: Date = .now) -> String {
        let time = date.formatted(.dateTime.hour().minute().locale(ImportFormat.locale))
        if Calendar.current.isDate(date, inSameDayAs: now) { return "às \(time)" }
        return "em \(Theme.short(date, Date.FormatStyle().day().month(.abbreviated))), \(time)"
    }
}

/// Why a write to the account failed, in the user's words.
enum AccountWriteProblem: Error {
    case unavailable, bankGone, categoryGone

    @MainActor
    static func message(_ error: any Error) -> String {
        switch error {
        case let error as AccountError: error.message
        case AccountWriteProblem.unavailable: AccountStatusView.unreadable
        case AccountWriteProblem.bankGone: "Esse banco não está mais na conta. Escolha outro e salve de novo."
        case AccountWriteProblem.categoryGone: "Essa categoria não está mais na conta. Escolha outra e salve de novo."
        case let error as StatementImportError: StatementImportCoordinator.describe(error)
        default: "Não foi possível salvar. Tente novamente."
        }
    }
}

/// A failed write, shown in the form itself so nothing typed is lost. When the
/// session expired it offers Entrar on top, and the form stays underneath.
struct AccountErrorNote: View {
    let account: Account
    let message: String
    let isExpired: Bool
    /// What can be done after signing in again.
    var retry = "salvar"
    @State private var signingIn = false

    private var signedInAgain: Bool { account.credentials?.cookie != nil }
    private var shown: String {
        isExpired && signedInAgain ? "Você entrou de novo. Já pode \(retry)." : message
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(shown, systemImage: "exclamationmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.redText)
            if isExpired && !signedInAgain {
                Button { signingIn = true } label: {
                    Text("Entrar").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.borderless)
            }
        }
        .onAppear(perform: announce)
        .onChange(of: shown) { announce() }
        .frame(maxWidth: .infinity, alignment: .leading)
        .loginSheet(account, isPresented: $signingIn)
    }

    private func announce() {
        AccessibilityNotification.Announcement(shown).post()
    }
}

extension View {
    /// Entrar on top of a form, which stays underneath; closes once signed in.
    func loginSheet(_ account: Account, isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            NavigationStack {
                LoginView(account: account, allowsSignOut: false)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { isPresented.wrappedValue = false } } }
            }
            .preferredColorScheme(.dark)
        }
        .onChange(of: account.credentials?.cookie) { _, cookie in
            if cookie != nil { isPresented.wrappedValue = false }
        }
    }
}

/// The save button of a form that writes to the account; without one it
/// offers Entrar on top, keeping what was typed.
struct AccountSaveButton: View {
    let account: Account?
    let title: String
    var accent: Color?
    let isSaving: Bool
    let canSave: Bool
    let save: () -> Void
    @State private var signingIn = false

    var body: some View {
        if let account {
            VStack {
                if account.isActive {
                    Button(action: save) {
                        if isSaving {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Salvando…")
                            }
                        } else {
                            Text(title)
                        }
                    }
                    .disabled(isSaving || !canSave)
                } else {
                    Button("Entrar para salvar") { signingIn = true }
                }
            }
            .buttonStyle(PrimaryButtonStyle(accent: accent))
            .loginSheet(account, isPresented: $signingIn)
        }
    }
}

/// "Sair da conta" with its confirmation; used by Conta and by an expired Entrar.
struct SignOutButton: View {
    let account: Account
    var onDone: () -> Void = {}
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        Button(role: .destructive) { confirming = true } label: {
            Text("Sair da conta").frame(minHeight: 44).contentShape(.rect)
        }
        .confirmationDialog("Sair da conta?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Sair", role: .destructive, action: signOut)
        } message: {
            Text("A cópia da conta sai deste aparelho. Os lançamentos que estão só no iPhone não são apagados.")
        }
        if let error {
            Text(error).foregroundStyle(Theme.redText)
        }
    }

    private func signOut() {
        Task {
            do {
                try await account.signOut()
                onDone()
            } catch {
                let message = (error as? AccountError ?? .storage).message
                self.error = message
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }
}

/// Total and each bank of the account.
struct BankBalanceList: View {
    let balances: [BankBalance]

    var body: some View {
        VStack(spacing: 12) {
            row("Total", nil, nil, balances.reduce(0) { $0 + $1.balance })
                .fontWeight(.semibold)
            ForEach(balances) { row($0.name, $0.type, $0.color, $0.balance) }
        }
    }

    private func row(_ name: String, _ type: String?, _ color: String?, _ balance: Decimal) -> some View {
        AdaptiveRow(spacing: 8) {
            HStack(spacing: 10) {
                if let color {
                    Circle().fill(Color(hexString: color)).frame(width: 10, height: 10).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if let type { Text(type).font(.footnote).foregroundStyle(Theme.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(ImportFormat.money(balance)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The site's category icons (`CATEGORY_ICONS` in Icon.tsx) as SF Symbols.
enum CategorySymbol {
    private static let symbols = [
        "cart": "cart", "car": "car", "home": "house", "bolt": "bolt", "heart": "heart", "film": "film",
        "bag": "bag", "cup": "cup.and.saucer", "book": "book", "phone": "iphone", "briefcase": "briefcase",
        "laptop": "laptopcomputer", "trend": "chart.line.uptrend.xyaxis", "gift": "gift",
        "refund": "arrow.uturn.backward", "dots": "ellipsis",
    ]

    static func name(_ icon: String) -> String { symbols[icon] ?? "ellipsis" }
}

extension Color {
    /// "#RRGGBB" as the API sends it; grey when unreadable.
    init(hexString: String) {
        self.init(hex: UInt32(hexString.dropFirst(), radix: 16) ?? 0xAEAEB2)
    }
}
