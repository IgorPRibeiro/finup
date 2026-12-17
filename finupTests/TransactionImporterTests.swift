import XCTest
import CoreData
@testable import finup

@MainActor
final class TransactionImporterTests: XCTestCase {
    private var persistence: PersistenceController!
    private var context: NSManagedObjectContext!

    private let sampleOFX = """
    <OFX>
    <STMTTRN>
    <DTPOSTED>20260203000000
    <TRNAMT>-45.90
    <FITID>FIT001
    <MEMO>PADARIA
    </STMTTRN>
    <STMTTRN>
    <DTPOSTED>20260205000000
    <TRNAMT>1500.00
    <FITID>FIT002
    <NAME>SALARIO
    </STMTTRN>
    <STMTTRN>
    <DTPOSTED>20260128000000
    <TRNAMT>-200.00
    <FITID>FIT003
    <MEMO>MES ANTERIOR
    </STMTTRN>
    </OFX>
    """

    override func setUp() {
        super.setUp()
        persistence = PersistenceController(inMemory: true)
        context = persistence.container.viewContext
    }

    override func tearDown() {
        context = nil
        persistence = nil
        super.tearDown()
    }

    func testPreviewInfersDominantMonthAndSplitsOutOfRange() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await importer.preview(
            data: sampleOFX.data(using: .utf8)!,
            parser: OFXStatementParser(),
            bankName: "Banco X",
            accountLabel: "0001"
        )

        XCTAssertEqual(preview.transactionsToImport.count, 2, "February has 2 movements, January has 1")
        XCTAssertEqual(preview.outOfRangeSkipped.count, 1)
        XCTAssertEqual(preview.duplicatesSkipped.count, 0)
        XCTAssertEqual(preview.netTotal, Decimal(string: "1454.10"))
    }

    func testCommitPersistsOnlyInRangeTransactions() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await importer.preview(
            data: sampleOFX.data(using: .utf8)!,
            parser: OFXStatementParser(),
            bankName: "Banco X",
            accountLabel: "0001"
        )
        let inserted = try await importer.commit(preview)
        XCTAssertEqual(inserted, 2)

        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        let stored = try context.fetch(request)
        XCTAssertEqual(stored.count, 2)
    }

    func testReimportingSameFileSkipsDuplicates() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let firstPreview = try await importer.preview(
            data: sampleOFX.data(using: .utf8)!,
            parser: OFXStatementParser(),
            bankName: "Banco X",
            accountLabel: "0001"
        )
        try await importer.commit(firstPreview)

        let secondPreview = try await importer.preview(
            data: sampleOFX.data(using: .utf8)!,
            parser: OFXStatementParser(),
            bankName: "Banco X",
            accountLabel: "0001"
        )
        XCTAssertEqual(secondPreview.transactionsToImport.count, 0)
        XCTAssertEqual(secondPreview.duplicatesSkipped.count, 2)

        let inserted = try await importer.commit(secondPreview)
        XCTAssertEqual(inserted, 0)

        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        let stored = try context.fetch(request)
        XCTAssertEqual(stored.count, 2, "Re-importing the same statement must not duplicate rows")
    }

    private let twoCoffeesCSV = """
        Data;Descrição;Valor
        03/02/2026;Cafe;-8,00
        03/02/2026;Cafe;-8,00
        """

    private func csvPreview(_ csv: String, _ importer: TransactionImporter) async throws -> ImportPreview {
        try await importer.preview(data: Data(csv.utf8), parser: CSVStatementParser(), bankName: "Banco X", accountLabel: nil)
    }

    private func storedCount() throws -> Int {
        try context.count(for: NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction"))
    }

    func testIdenticalRowsWithoutIDInTheSameFileAreBothImported() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await csvPreview(twoCoffeesCSV, importer)
        XCTAssertEqual(preview.transactionsToImport.count, 2)
        XCTAssertEqual(preview.duplicatesSkipped.count, 0)
        let inserted = try await importer.commit(preview)
        XCTAssertEqual(inserted, 2)
        XCTAssertEqual(try storedCount(), 2)
    }

    func testReimportingFileWithIdenticalRowsImportsNothing() async throws {
        let importer = TransactionImporter(container: persistence.container)
        try await importer.commit(try await csvPreview(twoCoffeesCSV, importer))
        let again = try await csvPreview(twoCoffeesCSV, importer)
        XCTAssertEqual(again.transactionsToImport.count, 0)
        XCTAssertEqual(again.duplicatesSkipped.count, 2)
        XCTAssertEqual(try storedCount(), 2)
    }

    func testStoreWithOneCoffeeFromOldVersionImportsOnlyTheSecond() async throws {
        let oldKey = DedupeKey.make(bankName: "Banco X", accountLabel: nil, date: try DateInterval.month(year: 2026, month: 2).start.addingTimeInterval(2 * 86400),
                                    amount: -8, description: "Cafe", externalIdentifier: nil)
        let old = ImportedTransaction(context: context)
        old.id = UUID(); old.date = Date(); old.amount = -8; old.transactionDescription = "Cafe"
        old.bankName = "Banco X"; old.currencyCode = "BRL"; old.dedupeKey = oldKey; old.importBatchID = UUID(); old.createdAt = Date()
        try context.save()

        let importer = TransactionImporter(container: persistence.container)
        let preview = try await csvPreview(twoCoffeesCSV, importer)
        XCTAssertEqual(preview.transactionsToImport.count, 1)
        XCTAssertEqual(preview.duplicatesSkipped.count, 1)
        let inserted = try await importer.commit(preview)
        XCTAssertEqual(inserted, 1)
        XCTAssertEqual(try storedCount(), 2)
    }

    func testRepeatedExternalIdentifierInTheSameFileIsStillDuplicate() async throws {
        let ofx = """
        <OFX>
        <STMTTRN>
        <DTPOSTED>20260203000000
        <TRNAMT>-8.00
        <FITID>SAME
        <MEMO>CAFE
        </STMTTRN>
        <STMTTRN>
        <DTPOSTED>20260203000000
        <TRNAMT>-8.00
        <FITID>SAME
        <MEMO>CAFE
        </STMTTRN>
        </OFX>
        """
        let preview = try await TransactionImporter(container: persistence.container)
            .preview(data: Data(ofx.utf8), parser: OFXStatementParser(), bankName: "Banco X", accountLabel: "1")
        XCTAssertEqual(preview.transactionsToImport.count, 1)
        XCTAssertEqual(preview.duplicatesSkipped.count, 1)
    }

    func testConfirmingStalePreviewDoesNotDuplicate() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await importer.preview(data: Data(sampleOFX.utf8), parser: OFXStatementParser(), bankName: "Banco X", accountLabel: "1")
        let inserted2 = try await importer.commit(preview); XCTAssertEqual(inserted2, 2)
        let inserted0 = try await importer.commit(preview); XCTAssertEqual(inserted0, 0)
        XCTAssertEqual(try context.count(for: NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")), 2)
    }

    func testCommitDoesNotSaveUnrelatedPendingEdits() async throws {
        let pending = ImportedTransaction(context: context)
        pending.transactionDescription = "Rascunho incompleto"
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await importer.preview(data: Data(sampleOFX.utf8), parser: OFXStatementParser(), bankName: "Banco X", accountLabel: "1")
        let inserted2 = try await importer.commit(preview); XCTAssertEqual(inserted2, 2)
        XCTAssertTrue(pending.isInserted)
        XCTAssertTrue(context.hasChanges)
        let reader = persistence.container.newBackgroundContext()
        try reader.performAndWait {
            XCTAssertEqual(try reader.count(for: NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")), 2)
        }
    }

    func testSQLiteStoreCanBeReopenedWithoutLosingAmountsOrDedupe() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.sqlite")
        let disk = PersistenceController(storeURL: url)
        let importer = TransactionImporter(container: disk.container)
        let preview = try await importer.preview(data: Data(sampleOFX.utf8), parser: OFXStatementParser(), bankName: "Banco X", accountLabel: "1")
        XCTAssertFalse(disk.container.viewContext.hasChanges, "Review must not write")
        try await importer.commit(preview)
        for store in disk.container.persistentStoreCoordinator.persistentStores {
            try disk.container.persistentStoreCoordinator.remove(store)
        }
        let reopened = PersistenceController(storeURL: url)
        let reader = TransactionImporter(container: reopened.container)
        let repeated = try await reader.preview(data: Data(sampleOFX.utf8), parser: OFXStatementParser(), bankName: "Banco X", accountLabel: "1")
        XCTAssertEqual(repeated.duplicatesSkipped.count, 2)
        XCTAssertTrue(repeated.transactionsToImport.isEmpty)
        let stored = try reopened.container.viewContext.fetch(NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction"))
        XCTAssertEqual(stored.compactMap { $0.amount?.decimalValue }.reduce(0, +), Decimal(string: "1454.10"))
        for store in reopened.container.persistentStoreCoordinator.persistentStores {
            try reopened.container.persistentStoreCoordinator.remove(store)
        }
    }

    func testMonthIncludesLastFractionalSecondButNotNextMonth() async throws {
        let month = try DateInterval.month(year: 2026, month: 2)
        struct StubParser: StatementParser {
            let rows: [ParsedTransaction]
            func parse(data: Data) throws -> ParsedStatement { ParsedStatement(transactions: rows, account: nil) }
        }
        let rows = [month.end.addingTimeInterval(-0.5), month.end].enumerated().map { index, date in
            ParsedTransaction(date: date, amount: -1, description: "Boundary", externalIdentifier: "id-\(index)", rawLine: "")
        }
        let preview = try await TransactionImporter(container: persistence.container).preview(data: Data(), parser: StubParser(rows: rows), bankName: "X", accountLabel: "1", month: month)
        XCTAssertEqual(preview.transactionsToImport.count, 1)
        XCTAssertEqual(preview.outOfRangeSkipped.count, 1)
    }

    func testSameBankDifferentAccountsRemainSeparate() async throws {
        let importer = TransactionImporter(container: persistence.container)
        for account in ["1111", "2222"] {
            let preview = try await importer.preview(data: Data(sampleOFX.utf8), parser: OFXStatementParser(), bankName: "Banco X", accountLabel: account)
            let inserted2 = try await importer.commit(preview); XCTAssertEqual(inserted2, 2)
        }
        XCTAssertEqual(try context.count(for: NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")), 4)
    }

    func testExpectedTotalMismatchIsReported() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await importer.preview(
            data: sampleOFX.data(using: .utf8)!,
            parser: OFXStatementParser(),
            bankName: "Banco X",
            accountLabel: "0001",
            expectedNetTotal: Decimal(string: "1000.00")
        )
        XCTAssertEqual(preview.matchesExpectedTotal, false)
        XCTAssertEqual(preview.discrepancy, Decimal(string: "454.10"))
    }

    func testExpectedTotalMatchIsReported() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await importer.preview(
            data: sampleOFX.data(using: .utf8)!,
            parser: OFXStatementParser(),
            bankName: "Banco X",
            accountLabel: "0001",
            expectedNetTotal: Decimal(string: "1454.10")
        )
        XCTAssertEqual(preview.matchesExpectedTotal, true)
        XCTAssertEqual(preview.discrepancy, 0)
    }

    // MARK: - Casos de borda (#15)

    func testRefundOnCardIsParsedAsPositiveAmountInTheSameImport() async throws {
        let preview = try await csvPreview("""
            Data;Descrição;Valor
            05/11/2026;Loja;-100,00
            06/11/2026;Estorno Loja;100,00
            """, TransactionImporter(container: persistence.container))
        XCTAssertEqual(preview.transactionsToImport.map(\.amount), [-100, 100])
    }

    func testInstallmentOnlyTheMonthRowCountsOthersAreOutOfRange() async throws {
        let preview = try await csvPreview("""
            Data;Descrição;Valor
            10/10/2026;Geladeira 1/3;-300,00
            10/11/2026;Geladeira 2/3;-300,00
            10/11/2026;Mercado;-50,00
            10/12/2026;Geladeira 3/3;-300,00
            """, TransactionImporter(container: persistence.container))
        XCTAssertEqual(preview.transactionsToImport.map(\.description).sorted(), ["Geladeira 2/3", "Mercado"])
        XCTAssertEqual(preview.outOfRangeSkipped.count, 2)
        XCTAssertEqual(preview.totalDebits, -350)
    }

    func testYearBoundaryRowsLandInTheRightMonthsInUTC() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let csv = """
            Data;Descrição;Valor
            31/12/2026;Ceia;-10,00
            01/01/2027;Festa;-20,00
            """
        let dec = try await importer.preview(data: Data(csv.utf8), parser: CSVStatementParser(), bankName: "B", accountLabel: nil,
                                             month: DateInterval.month(year: 2026, month: 12))
        XCTAssertEqual(dec.transactionsToImport.map(\.description), ["Ceia"])
        XCTAssertEqual(dec.outOfRangeSkipped.map(\.description), ["Festa"])
        let jan = try await importer.preview(data: Data(csv.utf8), parser: CSVStatementParser(), bankName: "B", accountLabel: nil,
                                             month: DateInterval.month(year: 2027, month: 1))
        XCTAssertEqual(jan.transactionsToImport.map(\.description), ["Festa"])
    }
}
