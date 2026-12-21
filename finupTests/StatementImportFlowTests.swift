import XCTest
@testable import finup

@MainActor
final class StatementImportFlowTests: XCTestCase {
    private func makeFlow() -> StatementImportFlow {
        let importer = TransactionImporter(container: PersistenceController(inMemory: true).container)
        return StatementImportFlow(importer: importer, failure: .storeUnavailable)
    }

    func testPipeBlocksContinueAndTextIsNotNormalized() {
        let flow = makeFlow()
        flow.bankName = "  Banco  Demo "
        flow.accountLabel = "Conta|1"
        XCTAssertNotNil(flow.formProblem)
        XCTAssertFalse(flow.canContinue)

        flow.accountLabel = "Conta 0001"
        XCTAssertTrue(flow.canContinue)
        XCTAssertEqual(flow.trimmedBank, "Banco  Demo", "only the ends are trimmed: dedupe keys use the exact text")
    }

    func testAccountMismatchUsesLastFourDigits() {
        let flow = makeFlow()
        func preview(_ label: String) -> ImportPreview {
            ImportPreview(bankName: "B", accountLabel: label,
                          sourceAccount: StatementAccount(bankID: nil, branchID: nil, accountID: "98765432"),
                          month: DateInterval(start: .now, duration: 1), transactionsToImport: [],
                          duplicatesSkipped: [], outOfRangeSkipped: [], expectedNetTotal: nil)
        }
        XCTAssertEqual(flow.accountMismatch(in: preview("Conta 0001")), "5432")
        XCTAssertNil(flow.accountMismatch(in: preview("final 5432")))
    }

    func testBankOptionsKeepImportedSpellingDedupeAndSort() {
        let options = StatementImportFlow.bankOptions(known: ["nubank", "Meu Banco", "ITAU"])
        XCTAssertTrue(options.contains("nubank"))
        XCTAssertFalse(options.contains("Nubank"))
        XCTAssertTrue(options.contains("ITAU"))
        XCTAssertFalse(options.contains("Itaú"))
        XCTAssertTrue(options.contains("Meu Banco"))
        XCTAssertEqual(options.count, StatementImportFlow.suggestedBanks.count + 1)
        XCTAssertEqual(options, options.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    func testTypingAKnownCardTurnsTheToggleOn() async throws {
        let persistence = PersistenceController(inMemory: true)
        let importer = TransactionImporter(container: persistence.container)
        let data = Data("Data;Descrição;Valor\n05/11/2026;Loja;-1,00".utf8)
        try await importer.commit(try await importer.preview(data: data, parser: CSVStatementParser(),
                                                             bankName: "Cartao", accountLabel: "1", isCard: true))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).csv")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let flow = StatementImportFlow(importer: importer, fileURL: file)
        for _ in 0..<500 where flow.isWorking { try await Task.sleep(for: .milliseconds(10)) }
        flow.bankName = "Cartao"
        XCTAssertFalse(flow.isCard)
        flow.accountLabel = "1"
        XCTAssertTrue(flow.isCard)
        flow.isCard = false
        XCTAssertFalse(flow.isCard, "can still be turned off")
    }
}
