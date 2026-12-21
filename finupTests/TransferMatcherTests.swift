import XCTest
import CoreData
@testable import finup

@MainActor
final class TransferMatcherTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        SpendingSummary.calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func c(_ id: Int, _ d: Date, _ amount: Decimal, _ source: String, _ text: String = "PIX") -> TransferMatcher.Candidate<Int> {
        .init(id: id, date: d, amount: amount, source: source, description: text)
    }

    func testPairInDifferentAccountsWithinTwoDaysIsMarked() {
        let ids = TransferMatcher.transferIDs([c(1, date(2026, 11, 10), -500, "Itau|1"), c(2, date(2026, 11, 12), 500, "Nubank|2")])
        XCTAssertEqual(ids, [1, 2])
    }

    func testSameAccountOrNoPairOrTooFarIsNotMarked() {
        XCTAssertTrue(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), -500, "Itau|1"), c(2, date(2026, 11, 10), 500, "Itau|1")]).isEmpty)
        XCTAssertTrue(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), -500, "Itau|1")]).isEmpty)
        XCTAssertTrue(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), -500, "Itau|1"), c(2, date(2026, 11, 13), 500, "Nubank|2")]).isEmpty)
        XCTAssertTrue(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), -500, "Itau|1"), c(2, date(2026, 11, 10), -500, "Nubank|2")]).isEmpty)
    }

    func testEachMovementBelongsToAtMostOnePair() {
        let ids = TransferMatcher.transferIDs([
            c(1, date(2026, 11, 10), -100, "A"), c(2, date(2026, 11, 10), 100, "B"), c(3, date(2026, 11, 11), 100, "C"),
        ])
        XCTAssertEqual(ids.count, 2)
    }

    func testPairAcrossMonthBoundary() {
        let ids = TransferMatcher.transferIDs([c(1, date(2026, 1, 31), -80, "A"), c(2, date(2026, 2, 1), 80, "B")])
        XCTAssertEqual(ids, [1, 2])
    }

    func testLoneBillPaymentDebitIsMarkedButCreditIsNot() {
        XCTAssertEqual(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), -900, "Itau|1", "Pagto Fatura Cartão")]), [1])
        XCTAssertTrue(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), 900, "Itau|1", "PAGAMENTO FATURA")]).isEmpty)
        XCTAssertTrue(TransferMatcher.isBillPayment("pagamento cartao"))
    }

    func testBillPaymentIsExcludedAndAccountPlusBillCloseTheMonth() {
        // Conta: salário 5000, mercado -300, pagamento da fatura -900. Cartão: compras -600 e -300, crédito do pagamento +900.
        let rows: [TransferMatcher.Candidate<Int>] = [
            c(1, date(2026, 11, 5), 5000, "Conta", "SALARIO"), c(2, date(2026, 11, 6), -300, "Conta", "MERCADO"),
            c(3, date(2026, 11, 10), -900, "Conta", "PAGTO FATURA"),
            c(4, date(2026, 11, 3), -600, "Cartao", "LOJA"), c(5, date(2026, 11, 4), -300, "Cartao", "FARMACIA"),
            c(6, date(2026, 11, 11), 900, "Cartao", "PAGAMENTO RECEBIDO"),
        ]
        let marked = TransferMatcher.transferIDs(rows)
        XCTAssertEqual(marked, [3, 6])
        let real = rows.filter { !marked.contains($0.id) }.map { (date: $0.date, amount: $0.amount) }
        let balance = SpendingSummary.monthBalance(real, containing: date(2026, 11, 15))
        XCTAssertEqual(balance.income, 5000)
        XCTAssertEqual(balance.spent, 1200)
    }

    func testImporterMarksPairAcrossStatementsAndModelDefaultIsFalse() async throws {
        let persistence = PersistenceController(inMemory: true)
        let importer = TransactionImporter(container: persistence.container)
        func tx(_ d: Date, _ a: Decimal, _ text: String) -> ParsedTransaction {
            ParsedTransaction(date: d, amount: a, description: text, externalIdentifier: nil, rawLine: text)
        }
        func commit(_ bank: String, _ month: Int, _ items: [ParsedTransaction]) async throws {
            let interval = try DateInterval.month(year: 2026, month: month, calendar: SpendingSummary.calendar)
            try await importer.commit(ImportPreview(bankName: bank, accountLabel: "1", sourceAccount: nil, month: interval,
                transactionsToImport: items, duplicatesSkipped: [], outOfRangeSkipped: [], expectedNetTotal: nil))
        }
        try await commit("Itau", 1, [tx(date(2026, 1, 31), -80, "PIX"), tx(date(2026, 1, 20), -10, "CAFE")])
        let context = persistence.container.viewContext
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        XCTAssertTrue(try context.fetch(request).allSatisfy { !$0.isTransfer })
        try await commit("Nubank", 2, [tx(date(2026, 2, 1), 80, "PIX")])
        context.refreshAllObjects()
        let marked = try context.fetch(request).filter(\.isTransfer)
        XCTAssertEqual(marked.count, 2)
        XCTAssertFalse(marked.contains { $0.transactionDescription == "CAFE" })
    }

    func testVoiceEntriesNeverPairWithImportedCredits() async throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let voice = ImportedTransaction(context: context)
        voice.id = UUID(); voice.date = date(2026, 2, 3); voice.amount = -50; voice.transactionDescription = "mercado"
        voice.bankName = "Voz"; voice.dedupeKey = "voice-1"; voice.importBatchID = VoiceBatchConstants.batchID; voice.createdAt = Date()
        try context.save()
        let importer = TransactionImporter(container: persistence.container)
        let interval = try DateInterval.month(year: 2026, month: 2, calendar: SpendingSummary.calendar)
        let credit = ParsedTransaction(date: date(2026, 2, 4), amount: 50, description: "PIX RECEBIDO", externalIdentifier: nil, rawLine: "x")
        try await importer.commit(ImportPreview(bankName: "Nubank", accountLabel: "1", sourceAccount: nil, month: interval,
            transactionsToImport: [credit], duplicatesSkipped: [], outOfRangeSkipped: [], expectedNetTotal: nil))
        context.refreshAllObjects()
        let rows = try context.fetch(NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction"))
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { !$0.isTransfer })
    }
}
