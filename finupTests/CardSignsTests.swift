import CoreData
import XCTest
@testable import finup

/// Card bill exported with positive purchases (#45).
@MainActor
final class CardSignsTests: XCTestCase {
    private let inverted = """
    date,title,amount
    2026-11-03,Mercado Demo,120.00
    2026-11-04,Farmacia Demo,30.00
    2026-11-06,Estorno Loja Demo,-10.00
    2026-11-08,Pagamento recebido,-500.00
    """

    private var persistence: PersistenceController!
    private var importer: TransactionImporter!

    override func setUp() async throws {
        persistence = PersistenceController(inMemory: true)
        importer = TransactionImporter(container: persistence.container)
    }

    private func preview(_ csv: String, isCard: Bool = true) async throws -> ImportPreview {
        try await importer.preview(data: Data(csv.utf8), parser: CSVStatementParser(),
                                   bankName: "Banco Demo", accountLabel: "1", isCard: isCard)
    }

    private func stored() throws -> [ImportedTransaction] {
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        return try persistence.container.viewContext.fetch(request)
    }

    func testTitleIsReadAsDescription() async throws {
        let preview = try await preview(inverted)
        XCTAssertEqual(preview.transactionsToImport.first?.description, "Mercado Demo")
    }

    func testInvertedPurchaseIsSpendingPaymentIsBillPaymentAndRefundStillAbates() async throws {
        var preview = try await preview(inverted)
        XCTAssertTrue(preview.signsLookInverted)
        preview.inverted = true
        XCTAssertEqual(preview.totalDebits, -150)
        XCTAssertEqual(preview.totalCredits, 510)
        try await importer.commit(preview)

        let rows = try stored()
        XCTAssertEqual(rows.map { $0.amount?.decimalValue }, [-120, -30, 10, 500])
        XCTAssertEqual(rows.map(\.isTransfer), [false, false, false, true])
        XCTAssertTrue(TransferMatcher.isRefund(amount: 10, description: rows[2].transactionDescription ?? "", isCard: true))
    }

    func testReimportingNeverDuplicatesInEitherDirection() async throws {
        for firstInverted in [true, false] {
            persistence = PersistenceController(inMemory: true)
            importer = TransactionImporter(container: persistence.container)
            var first = try await preview(inverted)
            first.inverted = firstInverted
            var stale = try await preview(inverted)
            stale.inverted = !firstInverted
            try await importer.commit(first)

            let again = try await preview(inverted)
            XCTAssertTrue(again.transactionsToImport.isEmpty)
            let staleCount = try await importer.commit(stale)
            XCTAssertEqual(staleCount, 0)
            XCTAssertEqual(try stored().count, 4)
        }
    }

    func testCorrectBillAndCheckingAccountShowNoWarning() async throws {
        let correct = """
        date,title,amount
        2026-11-03,Mercado Demo,-120.00
        2026-11-04,Farmacia Demo,-30.00
        2026-11-06,Estorno Loja Demo,10.00
        2026-11-08,Pagamento recebido,500.00
        2026-11-09,Ajuste,0.00
        """
        let card = try await preview(correct)
        XCTAssertFalse(card.signsLookInverted)
        XCTAssertFalse(card.inverted)
        let account = try await preview(inverted, isCard: false)
        XCTAssertFalse(account.signsLookInverted)
    }

    func testReviewingAgainGoesBackToTheFileSign() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).csv")
        try Data(inverted.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let flow = StatementImportFlow(importer: importer, fileURL: file)
        func settle() async throws {
            for _ in 0..<500 where flow.isWorking { try await Task.sleep(for: .milliseconds(10)) }
        }
        func current() throws -> ImportPreview {
            var preview: ImportPreview?
            if case .review(let shown) = flow.phase { preview = shown }
            return try XCTUnwrap(preview, "not in review")
        }
        try await settle()
        flow.bankName = "Banco Demo"
        flow.accountLabel = "1"
        flow.isCard = true
        flow.review()
        try await settle()
        flow.toggleInverted()
        XCTAssertTrue(try current().inverted)

        flow.editAccount()
        flow.isCard = false
        flow.review()
        try await settle()
        XCTAssertFalse(try current().inverted)
    }
}
