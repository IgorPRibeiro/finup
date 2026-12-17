//
//  FinanceStore.swift
//  finup
//

import CoreData
import UIKit

/// One imported movement, copied out of Core Data for the SwiftUI screens.
struct Movement: Identifiable, Equatable {
    let id: NSManagedObjectID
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

/// View of the store for the main screens; reloads after every import
/// (`StatementImported`). Writes only the manual transfer flag.
@MainActor
@Observable
final class FinanceStore {
    private(set) var movements: [Movement] = []
    private(set) var loadFailed = false
    /// Derived once per reload, not on every `body`.
    private(set) var points: [(date: Date, amount: Decimal)] = []
    private(set) var batches: [ImportBatch] = []
    private(set) var banks: [String] = []
    private(set) var spentToday: Decimal = 0
    /// The user's local day (UTC midnight); refreshed on reload, so "Hoje"
    /// follows midnight once the app becomes active again.
    private(set) var today = FinanceStore.today()

    @ObservationIgnored private let context: NSManagedObjectContext
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(context: NSManagedObjectContext) {
        self.context = context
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
    }

    func reload() {
        today = Self.today()
        // Fetching with no store open (device locked before first unlock) is
        // not a Swift error; wait for the next reload instead.
        guard context.persistentStoreCoordinator?.persistentStores.isEmpty == false else {
            loadFailed = true
            return
        }
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false), NSSortDescriptor(key: "createdAt", ascending: false)]
        do {
            let fetched = try context.fetch(request).compactMap { row -> Movement? in
                guard let date = row.date else { return nil }
                return Movement(
                    id: row.objectID, date: date, amount: row.amount?.decimalValue ?? 0,
                    title: row.transactionDescription ?? "", bankName: row.bankName ?? "",
                    accountLabel: row.accountLabel, batchID: row.importBatchID ?? Self.unbatched,
                    importedAt: row.createdAt ?? date, isTransfer: row.isTransfer
                )
            }
            loadFailed = false
            guard fetched != movements else {
                spentToday = Self.spent(on: today, in: fetched)
                return
            }
            movements = fetched
            points = fetched.filter { !$0.isTransfer }.map { ($0.date, $0.amount) }
            batches = Self.batches(fetched)
            banks = Set(fetched.map(\.bankName).filter { !$0.isEmpty }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            spentToday = Self.spent(on: today, in: fetched)
        } catch {
            loadFailed = true
        }
    }

    /// Manually marks/unmarks a movement as transfer, then reloads.
    func setTransfer(_ movement: Movement, _ value: Bool) {
        guard let row = try? context.existingObject(with: movement.id) as? ImportedTransaction else { return }
        row.isTransfer = value
        do { try context.save() } catch { context.rollback() }
        reload()
    }

    /// Rows saved without a batch id share one stable group.
    private static let unbatched = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// Latest movement's day, never in the future: charts and the month
    /// balance end there, so an older statement still shows up instead of
    /// an empty current month.
    var reference: Date { min(movements.first?.date ?? today, today) }

    static func spent(on day: Date, in movements: [Movement]) -> Decimal {
        movements.filter { $0.date == day && $0.amount < 0 && !$0.isTransfer }.reduce(0) { $0 - $1.amount }
    }

    // MARK: - Pure helpers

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
        let inMonth = movements.filter { $0.date >= interval.start && $0.date < interval.end && (bank == nil || $0.bankName == bank) }
        return Dictionary(grouping: inMonth, by: { $0.date })
            .map { (day: $0.key, items: $0.value) }
            .sorted { $0.day > $1.day }
    }
}
