//
//  TransactionImporter.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import CoreData
import Foundation

enum TransactionImporterError: Error {
    case noMonthSelected
}

/// Imports a bank statement for a single month into the local Core Data
/// store, protecting against duplicates and producing a preview for review
/// before anything is saved.
///
/// Flow: `preview(...)` never touches the store; `commit(...)` writes the
/// transactions the user confirmed from that same preview.
final class TransactionImporter {
    private let context: NSManagedObjectContext

    init(context: NSManagedObjectContext) {
        self.context = context
    }

    /// - Parameters:
    ///   - data: raw file contents.
    ///   - parser: the format-specific parser (OFX or CSV).
    ///   - bankName: identifies the bank these movements belong to.
    ///   - accountLabel: optional account/card identifier (helps keep two
    ///     accounts at the same bank from colliding on dedupe keys).
    ///   - month: the single month being imported; movements outside it are
    ///     reported separately rather than imported or silently dropped. When
    ///     `nil`, the month with the most transactions in the file is used
    ///     (statements are expected to already cover a single month).
    ///   - expectedNetTotal: optional total taken from the original
    ///     statement, used to check the import against the source.
    func preview(
        data: Data,
        parser: StatementParser,
        bankName: String,
        accountLabel: String?,
        month: DateInterval? = nil,
        expectedNetTotal: Decimal? = nil
    ) throws -> ImportPreview {
        let parsed = try parser.parse(data: data)
        guard let month = month ?? Self.inferDominantMonth(from: parsed) else {
            throw TransactionImporterError.noMonthSelected
        }

        var inRange: [ParsedTransaction] = []
        var outOfRange: [ParsedTransaction] = []
        for transaction in parsed {
            if transaction.date >= month.start && transaction.date < month.end {
                inRange.append(transaction)
            } else {
                outOfRange.append(transaction)
            }
        }

        var seenInFile = Set<String>()
        var uniqueInFile: [ParsedTransaction] = []
        var duplicates: [ParsedTransaction] = []
        for transaction in inRange {
            let key = DedupeKey.make(
                bankName: bankName,
                accountLabel: accountLabel,
                date: transaction.date,
                amount: transaction.amount,
                description: transaction.description,
                externalIdentifier: transaction.externalIdentifier
            )
            if seenInFile.contains(key) {
                duplicates.append(transaction)
            } else {
                seenInFile.insert(key)
                uniqueInFile.append(transaction)
            }
        }

        let existingKeys = try existingDedupeKeys(matching: seenInFile)
        var transactionsToImport: [ParsedTransaction] = []
        for transaction in uniqueInFile {
            let key = DedupeKey.make(
                bankName: bankName,
                accountLabel: accountLabel,
                date: transaction.date,
                amount: transaction.amount,
                description: transaction.description,
                externalIdentifier: transaction.externalIdentifier
            )
            if existingKeys.contains(key) {
                duplicates.append(transaction)
            } else {
                transactionsToImport.append(transaction)
            }
        }

        return ImportPreview(
            bankName: bankName,
            accountLabel: accountLabel,
            month: month,
            transactionsToImport: transactionsToImport,
            duplicatesSkipped: duplicates,
            outOfRangeSkipped: outOfRange,
            expectedNetTotal: expectedNetTotal
        )
    }

    /// Saves `preview.transactionsToImport` to the store. Returns the number
    /// of movements actually inserted.
    @discardableResult
    func commit(_ preview: ImportPreview, batchID: UUID = UUID()) throws -> Int {
        guard !preview.transactionsToImport.isEmpty else { return 0 }

        // Save in a separate context: a failed import must not roll back or
        // accidentally save edits belonging to other screens.
        let writer = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        writer.persistentStoreCoordinator = context.persistentStoreCoordinator
        writer.mergePolicy = NSMergePolicy.error
        let importer = TransactionImporter(context: writer)
        let candidates = preview.transactionsToImport.map { transaction in
            DedupeKey.make(bankName: preview.bankName, accountLabel: preview.accountLabel,
                           date: transaction.date, amount: transaction.amount,
                           description: transaction.description, externalIdentifier: transaction.externalIdentifier)
        }
        // The store may have changed while the review was open.
        var seen = try importer.existingDedupeKeys(matching: Set(candidates))
        var count = 0
        for (transaction, key) in zip(preview.transactionsToImport, candidates) {
            guard seen.insert(key).inserted else { continue }
            let entity = ImportedTransaction(context: writer)
            entity.id = UUID()
            entity.date = transaction.date
            entity.amount = transaction.amount as NSDecimalNumber
            entity.transactionDescription = transaction.description
            entity.bankName = preview.bankName
            entity.accountLabel = preview.accountLabel
            entity.currencyCode = "BRL"
            entity.externalIdentifier = transaction.externalIdentifier
            entity.dedupeKey = key
            entity.importBatchID = batchID
            entity.rawLine = transaction.rawLine
            entity.createdAt = Date()
            count += 1
        }
        try writer.save()
        return count
    }

    /// Picks the calendar month with the most movements in the parsed file.
    /// A real bank statement normally covers exactly one month, so this lets
    /// the import proceed without asking the user to type year/month first.
    static func inferDominantMonth(from transactions: [ParsedTransaction]) -> DateInterval? {
        guard !transactions.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!

        var counts: [DateComponents: Int] = [:]
        for transaction in transactions {
            let components = calendar.dateComponents([.year, .month], from: transaction.date)
            counts[components, default: 0] += 1
        }

        let dominant = counts.max { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            let lhsDate = calendar.date(from: lhs.key) ?? .distantPast
            let rhsDate = calendar.date(from: rhs.key) ?? .distantPast
            return lhsDate < rhsDate
        }
        guard let components = dominant?.key, let year = components.year, let month = components.month else {
            return nil
        }
        return try? DateInterval.month(year: year, month: month, calendar: calendar)
    }

    private func existingDedupeKeys(matching candidates: Set<String>) throws -> Set<String> {
        guard !candidates.isEmpty else { return [] }
        let request = NSFetchRequest<NSDictionary>(entityName: "ImportedTransaction")
        request.predicate = NSPredicate(format: "dedupeKey IN %@", candidates)
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["dedupeKey"]
        let results = try context.fetch(request)
        let keys = results.compactMap { $0["dedupeKey"] as? String }
        return Set(keys)
    }
}

extension DateInterval {
    /// Builds the interval covering a whole calendar month.
    static func month(year: Int, month: Int, calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()) throws -> DateInterval {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let start = calendar.date(from: components),
              let end = calendar.date(byAdding: DateComponents(month: 1), to: start) else {
            throw TransactionImporterError.noMonthSelected
        }
        return DateInterval(start: start, end: end)
    }
}
