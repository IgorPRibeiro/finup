//
//  TransactionImporter.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import CoreData
import Foundation

/// Where an import currently is, for a progress indicator. Reported from a
/// background thread: hop to the main actor before touching UI.
enum ImportStage: Equatable, Sendable {
    case reading
    case parsing
    case checkingDuplicates
    case saving(Double)
    /// Writing to the account: no fraction to show.
    case sending
}

/// A bank/account pair that already has movements in the store.
struct KnownAccount: Hashable, Sendable {
    let bankName: String
    let accountLabel: String?
    var isCard = false
}

/// Imports a bank statement for a single month into the local Core Data
/// store, protecting against duplicates and producing a preview for review
/// before anything is saved.
///
/// Flow: `preview(...)` never writes to the store; `commit(...)` writes the
/// transactions the user confirmed from that same preview. Both run off the
/// main thread and use their own background contexts.
///
/// `@unchecked Sendable`: the only state is the container, used just to
/// create background contexts, which is thread-safe.
final class TransactionImporter: @unchecked Sendable {
    typealias Progress = @Sendable (ImportStage) -> Void

    private static let fetchBatchSize = 500
    private let container: NSPersistentContainer

    init(container: NSPersistentContainer) {
        self.container = container
    }

    /// Reads a file picked by the user (security-scoped URLs included) and
    /// builds its preview. See `preview(data:...)` for the parameters.
    func preview(
        fileURL: URL,
        bankName: String,
        accountLabel: String?,
        month: DateInterval? = nil,
        expectedNetTotal: Decimal? = nil,
        isCard: Bool? = nil,
        progress: @escaping Progress = { _ in }
    ) async throws -> ImportPreview {
        let (data, parser) = try await Self.load(fileURL, progress: progress)
        return try await preview(data: data, parser: parser, bankName: bankName, accountLabel: accountLabel,
                                 month: month, expectedNetTotal: expectedNetTotal, isCard: isCard, progress: progress)
    }

    /// The whole file, with the same limits as a preview and without the store.
    @concurrent
    func statement(fileURL: URL, progress: @escaping Progress = { _ in }) async throws -> ParsedStatement {
        let (data, parser) = try await Self.load(fileURL, progress: progress)
        return try Self.parse(data, with: parser, progress: progress)
    }

    private static func load(_ url: URL, progress: Progress) async throws -> (Data, StatementParser) {
        guard let kind = StatementFileKind.detect(fromFileExtension: url.pathExtension) else {
            throw StatementImportError.unsupportedFormat
        }
        progress(.reading)
        return (try await read(url), kind.makeParser())
    }

    private static func parse(_ data: Data, with parser: StatementParser, progress: Progress) throws -> ParsedStatement {
        guard data.count <= StatementLimits.maxFileBytes else {
            throw StatementImportError.fileTooLarge(maxBytes: StatementLimits.maxFileBytes)
        }
        progress(.parsing)
        let statement = try parser.parse(data: data)
        guard statement.transactions.count <= StatementLimits.maxTransactions else {
            throw StatementImportError.tooManyTransactions(max: StatementLimits.maxTransactions)
        }
        return statement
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
    ///   - isCard: credit card account; `nil` takes what the file says.
    @concurrent
    func preview(
        data: Data,
        parser: StatementParser,
        bankName: String,
        accountLabel: String?,
        month: DateInterval? = nil,
        expectedNetTotal: Decimal? = nil,
        isCard: Bool? = nil,
        progress: @escaping Progress = { _ in }
    ) async throws -> ImportPreview {
        try requireStore()
        let statement = try Self.parse(data, with: parser, progress: progress)
        let parsed = statement.transactions
        guard let month = month ?? Self.inferDominantMonth(from: parsed) else {
            throw StatementImportError.noMonth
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
        var occurrences: [String: Int] = [:]
        var uniqueInFile: [(transaction: ParsedTransaction, keys: Keys, occurrence: Int)] = []
        var duplicates: [ParsedTransaction] = []
        for transaction in inRange {
            var occurrence = 1
            var keys = Self.keys(for: transaction, bankName: bankName, accountLabel: accountLabel)
            // Without an external id, identical rows are legitimate repeats: count them.
            if keys.key.hasPrefix("hash:") {
                occurrence = occurrences[keys.key, default: 0] + 1
                occurrences[keys.key] = occurrence
                if occurrence > 1 { keys = Self.keys(for: transaction, bankName: bankName, accountLabel: accountLabel, occurrence: occurrence) }
            }
            if seenInFile.insert(keys.key).inserted {
                uniqueInFile.append((transaction, keys, occurrence))
            } else {
                duplicates.append(transaction)
            }
        }

        progress(.checkingDuplicates)
        let existingKeys = try await existingDedupeKeys(matching: Set(uniqueInFile.flatMap(\.keys.all)))
        var transactionsToImport: [ParsedTransaction] = []
        var importOccurrences: [Int] = []
        for (transaction, keys, occurrence) in uniqueInFile {
            if keys.all.contains(where: existingKeys.contains) {
                duplicates.append(transaction)
            } else {
                transactionsToImport.append(transaction)
                importOccurrences.append(occurrence)
            }
        }

        return ImportPreview(
            bankName: bankName,
            accountLabel: accountLabel,
            sourceAccount: statement.account,
            month: month,
            transactionsToImport: transactionsToImport,
            occurrences: importOccurrences,
            duplicatesSkipped: duplicates,
            outOfRangeSkipped: outOfRange,
            expectedNetTotal: expectedNetTotal,
            isCard: isCard ?? statement.account?.isCard ?? false
        )
    }

    /// Saves `preview.transactionsToImport` to the store in one atomic save.
    /// Returns the number of movements actually inserted.
    @discardableResult
    @concurrent
    func commit(_ preview: ImportPreview, batchID: UUID = UUID(), progress: @escaping Progress = { _ in }) async throws -> Int {
        // The occurrence of each row comes from the preview: recomputing it here would lose the file context.
        let rows = preview.transactionsToImport.enumerated().map { index, transaction in
            let occurrence = preview.occurrences.indices.contains(index) ? preview.occurrences[index] : 1
            return (transaction: transaction,
                    keys: Self.keys(for: transaction, bankName: preview.bankName, accountLabel: preview.accountLabel, occurrence: occurrence))
        }
        guard !rows.isEmpty else { return 0 }
        try requireStore()

        // A dedicated context: a failed import must not roll back or
        // accidentally save edits belonging to other screens.
        let writer = container.newBackgroundContext()
        writer.mergePolicy = NSMergePolicy.error
        return try await writer.perform {
            // The store may have changed while the review was open.
            var seen = try Self.existingDedupeKeys(matching: Set(rows.flatMap(\.keys.all)), in: writer)
            var count = 0
            for (index, row) in rows.enumerated() {
                if index % Self.fetchBatchSize == 0 { progress(.saving(Double(index) / Double(rows.count))) }
                guard !row.keys.all.contains(where: seen.contains) else { continue }
                seen.insert(row.keys.key)
                let transaction = row.transaction
                let entity = ImportedTransaction(context: writer)
                entity.id = UUID()
                entity.date = transaction.date
                entity.amount = preview.amount(of: transaction) as NSDecimalNumber
                entity.transactionDescription = transaction.description
                entity.bankName = preview.bankName
                entity.accountLabel = preview.accountLabel
                entity.currencyCode = "BRL"
                entity.externalIdentifier = transaction.externalIdentifier
                entity.dedupeKey = row.keys.key
                entity.importBatchID = batchID
                entity.rawLine = transaction.rawLine
                entity.createdAt = Date()
                count += 1
            }
            // Before the only save, so the import stays atomic.
            if count > 0 { try Self.reclassify(after: preview, in: writer) }
            try writer.save()
            progress(.saving(1))
            return count
        }
    }

    /// Applies the card flag to the whole account and recomputes transfers and
    /// card-bill payments from scratch (an earlier mark may stop making sense
    /// once the other side is imported). Manual choices are left alone.
    /// ponytail: scans the whole store on every import; if it gets slow,
    /// limit it to a date window around the imported rows.
    private static func reclassify(after preview: ImportPreview, in context: NSManagedObjectContext) throws {
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        // `!=` alone would drop rows without a batch id.
        request.predicate = NSPredicate(format: "importBatchID == nil OR importBatchID != %@", VoiceBatchConstants.batchID as NSUUID)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true), NSSortDescriptor(key: "createdAt", ascending: true)]
        let rows = try context.fetch(request)
        for row in rows where row.bankName == preview.bankName && row.accountLabel == preview.accountLabel && row.isCard != preview.isCard {
            row.isCard = preview.isCard
        }
        let automatic = rows.filter { !$0.transferSetByUser }
        let ids = TransferMatcher.transferIDs(automatic.compactMap { row -> TransferMatcher.Candidate<NSManagedObjectID>? in
            guard let date = row.date, let amount = row.amount?.decimalValue else { return nil }
            return .init(id: row.objectID, date: date, amount: amount,
                         source: (row.bankName ?? "") + "|" + (row.accountLabel ?? ""),
                         description: row.transactionDescription ?? "", isCard: row.isCard)
        })
        for row in automatic where row.isTransfer != ids.contains(row.objectID) {
            row.isTransfer = ids.contains(row.objectID)
        }
    }

    /// Bank/account pairs already imported, for the import form.
    func knownAccounts() async throws -> [KnownAccount] {
        let context = container.newBackgroundContext()
        return try await context.perform {
            let request = NSFetchRequest<NSDictionary>(entityName: "ImportedTransaction")
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["bankName", "accountLabel", "isCard"]
            request.returnsDistinctResults = true
            var accounts: [KnownAccount] = []
            for row in try context.fetch(request) {
                guard let bank = row["bankName"] as? String else { continue }
                let label = row["accountLabel"] as? String
                let isCard = row["isCard"] as? Bool ?? false
                if let index = accounts.firstIndex(where: { $0.bankName == bank && $0.accountLabel == label }) {
                    accounts[index].isCard = accounts[index].isCard || isCard
                } else {
                    accounts.append(KnownAccount(bankName: bank, accountLabel: label, isCard: isCard))
                }
            }
            return accounts
        }
    }

    /// Picks the calendar month with the most movements in the parsed file.
    /// A real bank statement normally covers exactly one month, so this lets
    /// the import proceed without asking the user to type year/month first.
    static func inferDominantMonth(from transactions: [ParsedTransaction]) -> DateInterval? {
        guard !transactions.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt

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

    /// The key a movement is stored under, plus the keys older parser
    /// versions would have stored it under. Only `key` is ever written.
    private struct Keys: Sendable {
        let key: String
        let legacy: [String]
        var all: [String] { [key] + legacy }
    }

    private static func keys(for transaction: ParsedTransaction, bankName: String, accountLabel: String?, occurrence: Int = 1) -> Keys {
        func make(_ description: String, _ date: Date) -> String {
            DedupeKey.make(bankName: bankName, accountLabel: accountLabel, date: date, amount: transaction.amount,
                           description: description, externalIdentifier: transaction.externalIdentifier)
        }
        let key = DedupeKey.occurrence(make(transaction.description, transaction.date), occurrence)
        var legacy = [
            DedupeKey.legacyLatin1Description(transaction.description).map { DedupeKey.occurrence(make($0, transaction.date), occurrence) },
            DedupeKey.legacyTwoDigitYearDate(transaction.date).map { DedupeKey.occurrence(make(transaction.description, $0), occurrence) },
        ]
        if let previous = transaction.previousFields {
            let oldKey = DedupeKey.make(bankName: bankName, accountLabel: accountLabel, date: transaction.date,
                                        amount: transaction.amount, description: previous.description,
                                        externalIdentifier: previous.externalIdentifier)
            legacy.append(DedupeKey.occurrence(oldKey, occurrence))
        }
        return Keys(key: key, legacy: legacy.compactMap { $0 }.filter { $0 != key })
    }

    /// Fails fast when the store could not be opened (e.g. protected data
    /// before the first unlock) instead of saving to a coordinator without stores.
    private func requireStore() throws {
        guard !container.persistentStoreCoordinator.persistentStores.isEmpty else {
            throw StatementImportError.storeUnavailable
        }
    }

    @concurrent
    private static func read(_ url: URL) async throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > StatementLimits.maxFileBytes {
            throw StatementImportError.fileTooLarge(maxBytes: StatementLimits.maxFileBytes)
        }
        return try Data(contentsOf: url)
    }

    private func existingDedupeKeys(matching candidates: Set<String>) async throws -> Set<String> {
        guard !candidates.isEmpty else { return [] }
        let context = container.newBackgroundContext()
        return try await context.perform { try Self.existingDedupeKeys(matching: candidates, in: context) }
    }

    /// Call inside `context.perform`. Queries in batches so `IN` never gets
    /// tens of thousands of arguments.
    private static func existingDedupeKeys(matching candidates: Set<String>, in context: NSManagedObjectContext) throws -> Set<String> {
        let all = Array(candidates)
        var found = Set<String>()
        for start in stride(from: 0, to: all.count, by: fetchBatchSize) {
            let request = NSFetchRequest<NSDictionary>(entityName: "ImportedTransaction")
            request.predicate = NSPredicate(format: "dedupeKey IN %@", Array(all[start..<min(start + fetchBatchSize, all.count)]))
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["dedupeKey"]
            found.formUnion(try context.fetch(request).compactMap { $0["dedupeKey"] as? String })
        }
        return found
    }
}

extension DateInterval {
    /// Builds the interval covering a whole calendar month.
    static func month(year: Int, month: Int, calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()) throws -> DateInterval {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let start = calendar.date(from: components),
              let end = calendar.date(byAdding: DateComponents(month: 1), to: start) else {
            throw StatementImportError.noMonth
        }
        return DateInterval(start: start, end: end)
    }
}
