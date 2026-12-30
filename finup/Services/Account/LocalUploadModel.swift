//
//  LocalUploadModel.swift
//  finup
//
//  State of the upload screen and of the "only on this iPhone" notice (#62).
//

import CoreData
import UIKit

/// Newest `createdAt` already checked by a complete upload, per account.
/// Kept on sign out; Core Data is only read.
enum UploadMark {
    static func key(_ account: AccountCredentials) -> String {
        "uploadedThrough|\(account.site.absoluteString)|\(account.email.lowercased())"
    }

    static func save(_ rows: [LocalUpload.Row], for account: AccountCredentials, in defaults: UserDefaults) {
        guard let newest = rows.compactMap(\.createdAt).max() else { return }
        defaults.set(newest, forKey: key(account))
    }

    /// Local movements newer than the mark; all of them without one.
    static func unsent(_ context: NSManagedObjectContext, for account: AccountCredentials?, in defaults: UserDefaults) -> Int {
        guard context.persistentStoreCoordinator?.persistentStores.isEmpty == false else { return 0 }
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        if let account, let mark = defaults.object(forKey: key(account)) as? Date {
            request.predicate = NSPredicate(format: "createdAt > %@", mark as NSDate)
        }
        return (try? context.count(for: request)) ?? 0
    }
}

@MainActor
@Observable
final class LocalUploadModel {
    struct Preview: Sendable {
        var origins: [LocalUpload.OriginSummary]
        var plan: LocalUpload.Plan
    }

    struct Outcome: Equatable {
        var sent: Int
        var alreadyThere: Int
        var refused: Int
        var incomplete: Int
    }

    /// What a new plan depends on.
    struct Inputs: Equatable {
        let mapping: [LocalUpload.Origin: LocalUpload.Target]
        let updatedAt: Date?
        let isReady: Bool
        let isSending: Bool
    }

    typealias Planner = @Sendable ([LocalUpload.Row], [LocalUpload.Origin: LocalUpload.Target], AccountState) async -> Preview

    let account: Account
    /// Only what the user chose; the rest takes the suggestion.
    var mapping: [LocalUpload.Origin: LocalUpload.Target] = [:]
    private(set) var rows: [LocalUpload.Row]?
    private(set) var readFailed = false
    private(set) var preview: Preview?
    private(set) var isPlanning = false
    private(set) var isSending = false
    private(set) var sent = 0
    private(set) var total = 0
    private(set) var failure: (any Error)?
    private(set) var outcome: Outcome?
    /// Accepted by the server in earlier attempts on this screen.
    private(set) var sentBefore = 0

    /// What the first upload on this screen set out to send.
    @ObservationIgnored private var planned: Set<String>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let context: NSManagedObjectContext
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let planner: Planner
    @ObservationIgnored private let onMarked: () -> Void

    init(account: Account, context: NSManagedObjectContext, defaults: UserDefaults,
         planner: @escaping Planner = LocalUploadModel.background, onMarked: @escaping () -> Void = {}) {
        self.account = account
        self.context = context
        self.defaults = defaults
        self.planner = planner
        self.onMarked = onMarked
    }

    var inputs: Inputs {
        Inputs(mapping: mapping, updatedAt: account.updatedAt, isReady: rows != nil, isSending: isSending)
    }

    /// The pure plan off the main thread: seconds with many thousands of rows.
    nonisolated static let background: Planner = { rows, mapping, state in
        await Task.detached(priority: .userInitiated) {
            Preview(origins: LocalUpload.origins(rows, state: state), plan: LocalUpload.plan(rows, to: mapping, state: state))
        }.value
    }

    /// Reads the account first, so "already there" is not decided on an old copy.
    func load() async {
        await account.refresh()
        let background = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        background.persistentStoreCoordinator = context.persistentStoreCoordinator
        do {
            rows = try await Task.detached { try LocalUpload.read(background) }.value
        } catch {
            readFailed = true
        }
    }

    func replan() async {
        guard !isSending, let rows, let state = account.state else { return }
        generation += 1
        let mine = generation
        isPlanning = true
        let new = await planner(rows, mapping, state)
        // A newer choice or reading is on the way: this one is stale.
        guard mine == generation else { return }
        preview = new
        isPlanning = false
        // Everything is in the account already: same as a complete upload.
        if new.plan.transactions.isEmpty && account.refreshError == nil && !account.isExpired { mark(rows) }
    }

    /// The bank an origin goes to, as shown: a bank to create that exists by now is just that bank.
    func target(_ origin: LocalUpload.OriginSummary) -> LocalUpload.Target {
        let banks = account.state?.banks ?? []
        switch mapping[origin.origin] {
        case let .existing(id) where banks.contains { $0.id == id }: return .existing(id)
        case let .new(bank): return banks.contains { $0.id == bank.id } ? .existing(bank.id) : .new(bank)
        default: return origin.suggestion
        }
    }

    func send() async {
        guard !isSending, let rows, let preview, let credentials = account.credentials else { return }
        // Fixed from here on, so every block and "Continuar envio" use the banks on screen.
        for origin in preview.origins { mapping[origin.origin] = target(origin) }
        if planned == nil { planned = Set(preview.plan.transactions.map(\.id)) }
        sent = 0
        total = preview.plan.transactions.count
        failure = nil
        isSending = true
        let wasIdleDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = wasIdleDisabled
            isSending = false
        }
        do {
            let result = try await LocalUpload.send(rows, to: mapping, account: account) { [weak self] sent, total in
                self?.sent = sent
                self?.total = total
            }
            finish(rows, refused: result.refused, incomplete: result.incomplete, for: credentials)
        } catch {
            // The server may have written the block whose answer got lost.
            if !account.isExpired { await account.refresh() }
            guard !account.isExpired, account.refreshError == nil else {
                sentBefore += sent
                failure = error
                return
            }
            sentBefore = landed
            // That was the last block: there is nothing to continue.
            if sentBefore == planned?.count {
                finish(rows, refused: 0, incomplete: preview.plan.incomplete, for: credentials)
            } else {
                failure = error
            }
        }
    }

    private var landed: Int {
        (account.state?.transactions ?? []).count { planned?.contains($0.id) == true }
    }

    /// The four numbers always add up to the rows on the iPhone.
    private func finish(_ rows: [LocalUpload.Row], refused: Int, incomplete: Int, for credentials: AccountCredentials) {
        let sent = landed
        outcome = Outcome(sent: sent, alreadyThere: rows.count - sent - refused - incomplete,
                          refused: refused, incomplete: incomplete)
        if refused == 0 { mark(rows, for: credentials) }
    }

    private func mark(_ rows: [LocalUpload.Row], for credentials: AccountCredentials? = nil) {
        guard let credentials = credentials ?? account.credentials else { return }
        UploadMark.save(rows, for: credentials, in: defaults)
        onMarked()
    }
}
