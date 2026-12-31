//
//  LoginView.swift
//  finup
//

import SwiftUI

/// Entrar: site address, e-mail and password. The password is never stored.
struct LoginView: View {
    let account: Account
    /// Off when shown over a form, which signing out would strand.
    let allowsSignOut: Bool
    @State private var site: String
    @State private var email: String
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    init(account: Account, allowsSignOut: Bool = true) {
        self.account = account
        self.allowsSignOut = allowsSignOut
        let configured = Bundle.main.object(forInfoDictionaryKey: "FINUP_SITE_URL") as? String ?? ""
        _site = State(initialValue: account.credentials?.site.absoluteString ?? (configured.hasPrefix("$(") ? "" : configured))
        _email = State(initialValue: account.credentials?.email ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Entrar").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Use a conta do seu Finup Web.").font(.subheadline).foregroundStyle(Theme.secondary)
                if account.isExpired {
                    Label(AccountError.expired.message, systemImage: "exclamationmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.orange)
                }
                field("Endereço do site") {
                    TextField("Endereço do site", text: $site, prompt: Text("finup.example.com"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                }
                field("E-mail") {
                    TextField("E-mail", text: $email, prompt: Text("voce@example.com"))
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                }
                field("Senha") {
                    SecureField("Senha", text: $password, prompt: Text("Sua senha"))
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                }
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(Theme.redText)
                }
                Button(action: submit) {
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Entrando…")
                        }
                    } else {
                        Text("Entrar")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || site.isEmpty || email.isEmpty || password.isEmpty)
                if account.isExpired && allowsSignOut {
                    // The way back to the iPhone's data if the site is gone.
                    SignOutButton(account: account)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
    }

    private func field(_ title: String, @ViewBuilder input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 4)
                .accessibilityHidden(true) // the field already has this label
            input()
                .accessibilityLabel(title) // else VoiceOver reads the prompt
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .background(Theme.card, in: .rect(cornerRadius: 14))
        }
    }

    private func submit() {
        guard !busy, !site.isEmpty, !email.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await account.signIn(site: site, email: email, password: password)
                password = ""
            } catch is CancellationError {
            } catch let failure {
                let message = (failure as? AccountError ?? .serverDown).message
                error = message
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }
}
