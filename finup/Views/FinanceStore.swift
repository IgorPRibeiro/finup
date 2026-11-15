//
//  FinanceStore.swift
//  finup
//

import CoreData
import Foundation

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

    var source: String { [bankName, accountLabel].compactMap { $0 }.joined(separator: " · ") }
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

/// Read-only view of the store for the main screens; reloads after every
/// import (`StatementImported`). Never writes.
@MainActor
@Observable
final class FinanceStore {
    private(set) var movements: [Movement] = []
    private(set) var loadFailed = false

    @ObservationIgnored private let context: NSManagedObjectContext
    @ObservationIgnored private var observer: Task<Void, Never>?

    init(context: NSManagedObjectContext) {
        self.context = context
        reload()
        observer = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .init("StatementImported")) {
                self?.reload()
            }
        }
    }

    func reload() {
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false), NSSortDescriptor(key: "createdAt", ascending: false)]
        do {
            movements = try context.fetch(request).compactMap { row in
                guard let date = row.date else { return nil }
                return Movement(
                    id: row.objectID, date: date, amount: row.amount?.decimalValue ?? 0,
                    title: row.transactionDescription ?? "", bankName: row.bankName ?? "",
                    accountLabel: row.accountLabel, batchID: row.importBatchID ?? UUID(),
                    importedAt: row.createdAt ?? date
                )
            }
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    /// Latest movement's day: charts and the month balance end there, so an
    /// older statement still shows up instead of an empty current month.
    var reference: Date { movements.first?.date ?? Self.today() }

    var points: [(date: Date, amount: Decimal)] { movements.map { ($0.date, $0.amount) } }

    var batches: [ImportBatch] { Self.batches(movements) }

    /// What was spent on the user's current local day.
    var spentToday: Decimal {
        let today = Self.today()
        return movements.filter { $0.date == today && $0.amount < 0 }.reduce(0) { $0 - $1.amount }
    }

    // MARK: - Pure helpers

    /// The user's local calendar day expressed like stored dates (UTC midnight).
    static func today(now: Date = Date(), calendar local: Calendar = .current) -> Date {
        let parts = local.dateComponents([.year, .month, .day], from: now)
        return SpendingSummary.calendar.date(from: parts) ?? now
    }

    static func batches(_ movements: [Movement]) -> [ImportBatch] {
        var result: [ImportBatch] = []
        for (id, items) in Dictionary(grouping: movements, by: { $0.batchID }) {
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
    static func days(_ movements: [Movement], inMonthOf month: Date) -> [(day: Date, items: [Movement])] {
        guard let interval = SpendingSummary.calendar.dateInterval(of: .month, for: month) else { return [] }
        let inMonth = movements.filter { $0.date >= interval.start && $0.date < interval.end }
        return Dictionary(grouping: inMonth, by: { $0.date })
            .map { (day: $0.key, items: $0.value) }
            .sorted { $0.day > $1.day }
    }
}
