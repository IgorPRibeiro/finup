//
//  FinanceStore.swift
//  finup
//

import CoreData
import UIKit

/// One movement, copied out of Core Data or of the account for the SwiftUI screens.
struct Movement: Identifiable, Equatable {
    enum ID: Hashable {
        case local(NSManagedObjectID)
        case account(String)
    }

    let id: ID
    /// Calendar day at UTC midnight (as stored by the importer).
    let date: Date
    let amount: Decimal
    let title: String
    let bankName: String
    let accountLabel: String?
    let batchID: UUID
    let importedAt: Date
    /// Own-account transfer or card-bill payment: shown, never counted.
    var isTransfer = false
    /// Money coming back: reduces spending instead of counting as income.
    var isRefund = false
    /// Account only; on the device the bank is known by its name.
    var bankID: String?
    var category: AccountCategory?
    var isManual = false

    var bankKey: String { bankID ?? bankName }
    var source: String { [bankName, accountLabel].compactMap { $0 }.joined(separator: " · ") }
    var isVoiceEntry: Bool { batchID == VoiceBatchConstants.batchID }
}

/// Movements saved together by one import.
struct ImportBatch: Identifiable, Equatable {
    let id: UUID
    let source: String
    let importedAt: Date
    let firstDay: Date
    let lastDay: Date
    let count: Int
    let credits: Decimal
    let debits: Decimal
}

/// A bank the screens can filter by (`id` = name without an account).
struct BankOption: Identifiable, Equatable {
    let id: String
    let name: String
}

struct BankBalance: Identifiable, Equatable {
    let id: String
    let name: String
    let type: String
    let color: String
    let balance: Decimal
}

/// View of the data for the main screens: the account when there is one, else
/// Core Data. Reloads after every import (`StatementImported`) and account
/// change. Writes only the manual transfer choice, to the same place it reads.
@MainActor
@Observable
final class FinanceStore {
    private(set) var movements: [Movement] = []
    private(set) var loadFailed = false
    /// Derived once per reload, not on every `body`.
    private(set) var points: [SpendingPoint] = []
    private(set) var batches: [ImportBatch] = []
    private(set) var banks: [BankOption] = []
    private(set) var balances: [BankBalance] = []
    private(set) var usesAccount = false
    /// A transfer mark the account did not take; shown as an alert.
    var writeError: String?
    /// With an account: movements that exist only on this iPhone.
    private(set) var localOnlyCount = 0
    private(set) var spentToday: Decimal = 0
    /// The user's local day (UTC midnight); refreshed on reload, so "Hoje"
    /// follows midnight once the app becomes active again.
    private(set) var today = FinanceStore.today()

    let account: Account?
    @ObservationIgnored private let context: NSManagedObjectContext
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(context: NSManagedObjectContext, account: Account? = nil) {
        self.context = context
        self.account = account
        reload()
        // Block observers (not an async sequence) so a post right after
        // launch (demo seed, protected data available) is never missed.
        let names: [Notification.Name] = [.init("StatementImported"), UIApplication.didBecomeActiveNotification,
                                          UIApplication.significantTimeChangeNotification]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
        if let account {
            observers.append(NotificationCenter.default.addObserver(forName: Account.changed, object: account, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            })
        }
    }

    /// Pull to refresh.
    func refresh() async {
        if usesAccount { await account?.refresh() } else { reload() }
    }

    func reload() {
        today = Self.today()
        if let account, account.isActive {
            reload(from: account)
        } else {
            reloadLocal()
        }
    }

    private func reload(from account: Account) {
        usesAccount = true
        loadFailed = account.isUnreadable
        movements = account.state.map(Self.movements) ?? []
        points = Self.points(movements)
        batches = []
        banks = account.state?.banks.map { BankOption(id: $0.id, name: $0.name) } ?? []
        balances = account.state.map(Self.balances) ?? []
        spentToday = Self.spent(on: today, in: movements)
        let storeOpen = context.persistentStoreCoordinator?.persistentStores.isEmpty == false
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        localOnlyCount = storeOpen ? (try? context.count(for: request)) ?? 0 : 0
    }

    private func reloadLocal() {
        let leftAccount = usesAccount
        if leftAccount {
            // Nothing of the account stays on screen, even if the store is closed.
            usesAccount = false
            movements = []
            points = []
            banks = []
            balances = []
            spentToday = 0
            localOnlyCount = 0
        }
        // Fetching with no store open (device locked before first unlock) is
        // not a Swift error; wait for the next reload instead.
        guard context.persistentStoreCoordinator?.persistentStores.isEmpty == false else {
            loadFailed = true
            return
        }
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false), NSSortDescriptor(key: "createdAt", ascending: false)]
        // The importer changes existing rows from another context.
        request.shouldRefreshRefetchedObjects = true
        do {
            let fetched = try context.fetch(request).compactMap { row -> Movement? in
                guard let date = row.date else { return nil }
                let amount = row.amount?.decimalValue ?? 0
                let title = row.transactionDescription ?? ""
                return Movement(
                    id: .local(row.objectID), date: date, amount: amount,
                    title: title, bankName: row.bankName ?? "",
                    accountLabel: row.accountLabel, batchID: row.importBatchID ?? Self.unbatched,
                    importedAt: row.createdAt ?? date, isTransfer: row.isTransfer,
                    isRefund: TransferMatcher.isRefund(amount: amount, description: title, isCard: row.isCard)
                )
            }
            loadFailed = false
            guard fetched != movements || leftAccount else {
                spentToday = Self.spent(on: today, in: fetched)
                return
            }
            movements = fetched
            points = Self.points(fetched)
            batches = Self.batches(fetched)
            banks = Set(fetched.map(\.bankName).filter { !$0.isEmpty })
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { BankOption(id: $0, name: $0) }
            spentToday = Self.spent(on: today, in: fetched)
        } catch {
            loadFailed = true
        }
    }

    /// Manually marks/unmarks a movement as transfer, then reloads.
    func setTransfer(_ movement: Movement, _ value: Bool) {
        guard case .local(let id) = movement.id,
              let row = try? context.existingObject(with: id) as? ImportedTransaction else { return }
        row.isTransfer = value
        row.transferSetByUser = true
        do { try context.save() } catch { context.rollback() }
        reload()
    }

    /// The same on the account, over what it has now: a movement deleted on
    /// the site is not created again.
    func setTransfer(onAccount id: String, _ value: Bool) async {
        guard let account else { return }
        do {
            let skipped = try await account.commit { state in
                var changes = AccountChanges()
                guard var item = state.transactions.first(where: { $0.id == id }) else { return changes }
                item.isTransfer = value
                item.transferSetByUser = true
                changes.put.transactions = [item]
                return changes
            }
            if skipped.contains(id) { throw AccountError.rejected }
        } catch {
            writeError = AccountWriteProblem.message(error)
        }
    }

    /// Rows saved without a batch id share one stable group.
    private static let unbatched = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// Latest movement's day, never in the future: charts and the month
    /// balance end there, so an older statement still shows up instead of
    /// an empty current month.
    /// With an account it is today, as on the site (current month).
    var reference: Date { usesAccount ? today : min(movements.first?.date ?? today, today) }

    /// What counts in totals: transfers and bill payments are left out.
    static func points(_ movements: [Movement]) -> [SpendingPoint] {
        movements.filter { !$0.isTransfer }.map { SpendingPoint(date: $0.date, amount: $0.amount, isRefund: $0.isRefund) }
    }

    static func spent(on day: Date, in movements: [Movement]) -> Decimal {
        points(movements).filter { $0.date == day && $0.isSpending }.reduce(0) { $0 - $1.amount }
    }

    // MARK: - Pure helpers

    /// Newest first; on the same day, the last of the list first (as the site).
    static func movements(_ state: AccountState) -> [Movement] {
        let banks = Dictionary(state.banks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categories = Dictionary(state.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return state.transactions.enumerated()
            .sorted { ($0.element.date, $0.offset) > ($1.element.date, $1.offset) }
            .compactMap { _, item in
                guard let date = day(item.date) else { return nil }
                let amount = money(item.cents)
                let bank = banks[item.bankId]
                return Movement(
                    id: .account(item.id), date: date, amount: amount, title: item.name,
                    bankName: bank?.name ?? "", accountLabel: nil, batchID: unbatched, importedAt: date,
                    isTransfer: item.isTransfer,
                    isRefund: TransferMatcher.isRefund(amount: amount, description: item.name, isCard: bank?.type == .card),
                    bankID: item.bankId,
                    category: categories[item.categoryId]
                        ?? AccountCategory(id: item.categoryId, name: "Outros", icon: "dots", color: "#AEAEB2", kind: .both),
                    isManual: item.source == .manual
                )
            }
    }

    /// Initial balance plus every movement of the bank (`bankBalance` on the site).
    static func balances(_ state: AccountState) -> [BankBalance] {
        let sums = state.transactions.reduce(into: [String: Int]()) { $0[$1.bankId, default: 0] += $1.cents }
        return state.banks.map {
            BankBalance(id: $0.id, name: $0.name, type: $0.type.rawValue, color: $0.color,
                        balance: money($0.initialCents + (sums[$0.id] ?? 0)))
        }
    }

    static func money(_ cents: Int) -> Decimal { Decimal(cents) / 100 }

    private static func day(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return SpendingSummary.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Spending of one month per category, largest first (`spentByCategory` on the site).
    static func spentByCategory(_ movements: [Movement], inMonthOf month: Date, bank: String? = nil) -> [(category: AccountCategory, spent: Decimal)] {
        var sums: [AccountCategory: Decimal] = [:]
        for movement in days(movements, inMonthOf: month, bank: bank).flatMap(\.items) {
            guard let category = movement.category, !movement.isTransfer, movement.amount < 0 || movement.isRefund else { continue }
            sums[category, default: 0] -= movement.amount
        }
        return sums.filter { $0.value > 0 }
            .sorted { ($0.value, $1.key.name) > ($1.value, $0.key.name) }
            .map { (category: $0.key, spent: $0.value) }
    }

    /// The user's local calendar day expressed like stored dates (UTC midnight).
    static func today(now: Date = Date(), calendar local: Calendar = .current) -> Date {
        let parts = local.dateComponents([.year, .month, .day], from: now)
        return SpendingSummary.calendar.date(from: parts) ?? now
    }

    static func batches(_ movements: [Movement]) -> [ImportBatch] {
        var result: [ImportBatch] = []
        let importedMovements = movements.filter { !$0.isVoiceEntry }
        for (id, items) in Dictionary(grouping: importedMovements, by: { $0.batchID }) {
            let days = items.map(\.date)
            var credits: Decimal = 0
            var debits: Decimal = 0
            for item in items {
                if item.amount > 0 { credits += item.amount } else { debits -= item.amount }
            }
            result.append(ImportBatch(
                id: id, source: items[0].source,
                importedAt: items.map(\.importedAt).max() ?? items[0].importedAt,
                firstDay: days.min() ?? items[0].date, lastDay: days.max() ?? items[0].date,
                count: items.count, credits: credits, debits: debits
            ))
        }
        return result.sorted { $0.importedAt > $1.importedAt }
    }

    /// Movements of one month grouped by day, newest day first.
    static func days(_ movements: [Movement], inMonthOf month: Date, bank: String? = nil) -> [(day: Date, items: [Movement])] {
        guard let interval = SpendingSummary.calendar.dateInterval(of: .month, for: month) else { return [] }
        let inMonth = movements.filter { $0.date >= interval.start && $0.date < interval.end && (bank == nil || $0.bankKey == bank) }
        return Dictionary(grouping: inMonth, by: { $0.date })
            .map { (day: $0.key, items: $0.value) }
            .sorted { $0.day > $1.day }
    }
}
