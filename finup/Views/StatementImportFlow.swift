//
//  StatementImportFlow.swift
//  finup
//

import Foundation

/// State of the import sheet: progress → bank/account form → review → saved,
/// or an error. With an account the form and the review are the account's own,
/// and nothing touches Core Data. One importer call runs at a time (`task`), so repeated taps
/// never start a second preview or commit.
@MainActor
@Observable
final class StatementImportFlow {
    enum Exit { case close, pickAnother }

    enum Phase {
        case working(ImportStage)
        case form
        case review(ImportPreview)
        case accountReview(AccountReview)
        /// `nil`: unexpected error (no details shown).
        case failed(StatementImportError?)
        case done(Int)
    }

    /// The whole file planned against the account's last reading.
    struct AccountReview {
        let bank: AccountBank
        let rows: [AccountTransaction]
        let duplicates: Int
        let inverted: Bool
        let signsLookInverted: Bool
        /// The file says card, the bank is not one.
        let cardFileOnOtherBank: Bool
        let firstDay: Date?
        let lastDay: Date?
        let bill: StatementBill?
        /// The last attempt to save it.
        var error: (any Error)?
    }

    private(set) var phase: Phase
    /// Set when this import goes to the account; decided once, when it starts.
    let account: Account?
    /// The account's bank chosen in the form.
    var bankID: String?
    var bankName = "" { didSet { markKnownCard() } }
    var accountLabel = "" { didSet { markKnownCard() } }
    var isCard = false
    private(set) var knownAccounts: [KnownAccount] = []
    /// Account declared by the OFX file (CSV has none).
    private(set) var fileAccount: StatementAccount?
    private(set) var storeRetryFailed = false

    @ObservationIgnored var onExit: (Exit) -> Void = { _ in }
    @ObservationIgnored private let importer: TransactionImporter
    @ObservationIgnored private let fileURL: URL?
    /// Whatever `account` was at the start, to check again before a local save.
    @ObservationIgnored private let sharedAccount: Account?
    @ObservationIgnored private var statement: ParsedStatement?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Progress from an earlier step can arrive late; it is dropped.
    @ObservationIgnored private var generation = 0

    init(importer: TransactionImporter, fileURL: URL, account: Account? = nil) {
        sharedAccount = account
        self.account = account?.isActive == true ? account : nil
        self.importer = importer
        self.fileURL = fileURL
        phase = .working(.reading)
        probe()
    }

    /// Opened when the store is not available yet; there is no file to read.
    init(importer: TransactionImporter, failure: StatementImportError) {
        sharedAccount = nil
        account = nil
        self.importer = importer
        self.fileURL = nil
        phase = .failed(failure)
    }

    var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    // MARK: - Form

    /// Last four digits of the file's account, the only part ever shown.
    var fileAccountSuffix: String? {
        // A PDF bill may not show the card number: no digits, no suffix.
        fileAccount.flatMap { $0.accountID.isEmpty ? nil : String($0.accountID.suffix(4)) }
    }

    /// Text is kept as typed (only the ends are trimmed, as before) because
    /// bank/account are part of the dedupe keys of already imported rows.
    var trimmedBank: String { bankName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedAccount: String { accountLabel.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// `|` separates the fields of a dedupe key.
    var formProblem: String? {
        (bankName + accountLabel).contains("|") ? "Não use o caractere “|” no banco nem na conta." : nil
    }

    var selectedBank: AccountBank? {
        account?.state?.banks.first { $0.id == bankID }
    }

    var canContinue: Bool {
        if account != nil { return selectedBank != nil }
        return formProblem == nil && !trimmedBank.isEmpty && !trimmedAccount.isEmpty
    }

    static let suggestedBanks = ["Nubank", "Itaú", "Bradesco", "Banco do Brasil", "Caixa", "Santander", "Inter", "C6"]

    /// Imported banks plus suggestions. The imported spelling wins over a
    /// suggestion that differs only by case/accents: it is part of the dedupe key.
    static func bankOptions(known: [String]) -> [String] {
        var result: [String] = []
        for name in known + suggestedBanks
        where !result.contains(where: { $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            result.append(name)
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The user's list ("Voz" entries are not an imported bank).
    var bankOptions: [String] {
        BankList.shared.banks(known: knownAccounts.map(\.bankName).filter { $0 != VoiceBatchConstants.bankName })
    }

    /// A bank already imported under a different spelling ("nubank" vs
    /// "Nubank"): offered, never applied silently.
    var knownBankSpelling: String? {
        let typed = trimmedBank
        guard !typed.isEmpty else { return nil }
        return knownAccounts.lazy.map(\.bankName)
            .first { $0 != typed && $0.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Known accounts whose label mentions the file's account number. Only
    /// offered: the same last four digits can exist at another bank.
    var fileAccountCandidates: [KnownAccount] {
        guard let suffix = fileAccountSuffix else { return [] }
        return knownAccounts.filter { $0.accountLabel?.contains(suffix) == true }
    }

    func use(_ account: KnownAccount) {
        bankName = account.bankName
        accountLabel = account.accountLabel ?? ""
        isCard = account.isCard || fileAccount?.isCard == true
    }

    func isSelected(_ account: KnownAccount) -> Bool {
        account.bankName == trimmedBank && (account.accountLabel ?? "") == trimmedAccount
    }

    /// Typing a known card must not silently clear the flag of the whole
    /// account on import; the toggle can still be turned off afterwards.
    private func markKnownCard() {
        if knownAccounts.contains(where: { $0.isCard && isSelected($0) }) { isCard = true }
    }

    /// The account typed does not mention the file's account number.
    func accountMismatch(in preview: ImportPreview) -> String? {
        guard let suffix = preview.sourceAccount.map({ String($0.accountID.suffix(4)) }),
              !suffix.isEmpty, preview.accountLabel?.contains(suffix) != true else { return nil }
        return suffix
    }

    // MARK: - Steps

    func editAccount() {
        guard !isWorking else { return }
        phase = .form
    }

    /// A new `review()` starts again from the file's sign.
    func toggleInverted() {
        if case .accountReview(let review) = phase { return planForAccount(inverted: !review.inverted) }
        guard case .review(var preview) = phase else { return }
        preview.inverted.toggle()
        phase = .review(preview)
    }

    func review() {
        guard canContinue, let fileURL else { return }
        if account != nil { return planForAccount(inverted: false) }
        let bank = trimmedBank, account = trimmedAccount, isCard = isCard
        run(from: .reading) { flow in
            let preview = try await flow.importer.preview(fileURL: fileURL, bankName: bank, accountLabel: account, isCard: isCard, progress: flow.progress)
            flow.phase = .review(preview)
        }
    }

    func save(_ preview: ImportPreview) {
        guard sharedAccount?.isActive != true else {
            phase = .failed(.accountUnavailable)
            return
        }
        run(from: .saving(0)) { flow in
            let count = try await flow.importer.commit(preview, progress: flow.progress)
            NotificationCenter.default.post(name: .init("StatementImported"), object: nil)
            if count > 0 { BankList.shared.imported(preview.bankName) }
            flow.phase = .done(count)
        }
    }

    /// Retries opening the store (or reading the account). Never offers to delete data.
    func retryStore() {
        if let account {
            account.restore()
            storeRetryFailed = true // shown only if it fails again
            probe()
            return
        }
        PersistenceController.shared.loadStores()
        storeRetryFailed = PersistenceController.shared.loadError != nil
        guard !storeRetryFailed else { return }
        if fileURL == nil {
            onExit(.pickAnother)
        } else {
            probe()
        }
    }

    // MARK: - Account

    private func planForAccount(inverted: Bool) {
        guard let state = account?.state, let bank = selectedBank, let statement else { return }
        let transactions = statement.transactions
        let plan = AccountImport.plan(state, bankId: bank.id, transactions: transactions, inverted: inverted)
        let isCard = bank.type == .card
        phase = .accountReview(AccountReview(
            bank: bank, rows: plan.rows, duplicates: plan.duplicates, inverted: inverted,
            signsLookInverted: TransferMatcher.signsLookInverted(transactions, isCard: isCard),
            cardFileOnOtherBank: statement.account?.isCard == true && !isCard,
            firstDay: transactions.map(\.date).min(), lastDay: transactions.map(\.date).max(),
            bill: statement.bill))
    }

    /// A failure goes back to the same review: the rows keep their ids, so
    /// trying again never duplicates.
    func save(_ review: AccountReview) {
        guard let account else { return }
        run(from: .sending) { flow in
            do {
                var sent: [AccountTransaction] = []
                let skipped = try await account.commit { state in
                    guard state.banks.contains(where: { $0.id == review.bank.id }) else { throw AccountWriteProblem.bankGone }
                    // It may have arrived since the review, even from a try that seemed to fail.
                    let taken = Set(state.transactions.compactMap(\.dedupeKey))
                    sent = review.rows.filter { row in row.dedupeKey.map { !taken.contains($0) } ?? true }
                    return try AccountImport.importChanges(state, rows: sent)
                }
                flow.phase = .done(sent.count { !skipped.contains($0.id) })
            } catch {
                var review = review
                review.error = error
                flow.phase = .accountReview(review)
            }
        }
    }

    private func probeForAccount(_ account: Account, fileURL: URL) {
        run(from: .reading) { flow in
            if account.state == nil { await account.refresh() }
            guard !account.isUnreadable, let state = account.state else { throw StatementImportError.accountUnavailable }
            flow.statement = try await flow.importer.statement(fileURL: fileURL, progress: flow.progress)
            flow.bankID = state.defaultBankID
            flow.phase = .form
        }
    }

    // MARK: - Private

    /// Reads the file once before asking for the account, to show file
    /// errors early and suggest the account from the OFX itself.
    /// ponytail: the file is parsed again in `review()` with the real
    /// bank/account (dedupe keys depend on them); add a parse-only importer
    /// API if 10 MB files ever feel slow.
    private func probe() {
        guard let fileURL else { return }
        if let account { return probeForAccount(account, fileURL: fileURL) }
        run(from: .reading) { flow in
            flow.knownAccounts = try await flow.importer.knownAccounts()
                .sorted { ($0.bankName, $0.accountLabel ?? "") < ($1.bankName, $1.accountLabel ?? "") }
            let probe = try await flow.importer.preview(fileURL: fileURL, bankName: "", accountLabel: nil, progress: flow.progress)
            flow.fileAccount = probe.sourceAccount
            flow.isCard = probe.sourceAccount?.isCard ?? false
            flow.phase = .form
        }
    }

    private func run(from stage: ImportStage, _ work: @escaping @MainActor (StatementImportFlow) async throws -> Void) {
        guard task == nil else { return }
        generation += 1
        phase = .working(stage)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await work(self)
            } catch {
                phase = .failed(error as? StatementImportError)
            }
            task = nil
        }
    }

    /// Called off the main thread by the importer.
    private var progress: TransactionImporter.Progress {
        let current = generation
        return { [weak self] stage in
            Task { @MainActor in
                guard let self, self.generation == current, case .working(let shown) = self.phase else { return }
                if case .saving(let old) = shown, case .saving(let new) = stage, new < old { return }
                self.phase = .working(stage)
            }
        }
    }
}
