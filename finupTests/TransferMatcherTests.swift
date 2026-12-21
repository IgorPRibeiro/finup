import XCTest
import CoreData
@testable import finup

@MainActor
final class TransferMatcherTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        SpendingSummary.calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func c(_ id: Int, _ d: Date, _ amount: Decimal, _ source: String, _ text: String = "PIX", card: Bool = false) -> TransferMatcher.Candidate<Int> {
        .init(id: id, date: d, amount: amount, source: source, description: text, isCard: card)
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
            c(4, date(2026, 11, 3), -600, "Cartao", "LOJA", card: true), c(5, date(2026, 11, 4), -300, "Cartao", "FARMACIA", card: true),
            c(6, date(2026, 11, 11), 900, "Cartao", "PAGAMENTO RECEBIDO", card: true),
        ]
        let marked = TransferMatcher.transferIDs(rows)
        XCTAssertEqual(marked, [3, 6])
        let real = rows.filter { !marked.contains($0.id) }.map { SpendingPoint(date: $0.date, amount: $0.amount) }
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

    // MARK: - Cartão, fatura e estorno

    func testBillPaymentTextsIgnoreAccentsPunctuationAndDeDaDo() {
        for text in ["Pagamento de fatura", "PGTO. DA FATURA", "Pagamento do cartão", "PAG*FATURA", "Fatura do Cartão"] {
            XCTAssertTrue(TransferMatcher.isBillPayment(text), text)
        }
        XCTAssertFalse(TransferMatcher.isBillPayment("Pagamento cartão de débito"))
    }

    func testCardPurchaseNeverPairsAndIsNeverABillPayment() {
        XCTAssertTrue(TransferMatcher.transferIDs([
            c(1, date(2026, 11, 10), -50, "Cartao", "LOJA", card: true), c(2, date(2026, 11, 10), 50, "Conta", "PIX RECEBIDO"),
            c(3, date(2026, 11, 10), -70, "Cartao", "PAGAMENTO FATURA", card: true),
        ]).isEmpty)
    }

    func testRefundsNeverPair() {
        XCTAssertTrue(TransferMatcher.transferIDs([
            c(1, date(2026, 11, 10), -50, "Conta"), c(2, date(2026, 11, 10), 50, "Outra", "Reembolso"),
            c(3, date(2026, 11, 10), -60, "Conta"), c(4, date(2026, 11, 10), 60, "Cartao", "Estorno loja", card: true),
        ]).isEmpty)
    }

    func testCardCreditWithoutRefundWordPairsWithTheBillDebit() {
        XCTAssertEqual(TransferMatcher.transferIDs([
            c(1, date(2026, 11, 10), -900, "Conta", "Pagamento de fatura"),
            c(2, date(2026, 11, 10), 900, "Cartao", "Crédito automático", card: true),
        ]), [1, 2])
    }

    func testCardPaymentCreditIsMarkedAloneButAReversedPaymentIsARefund() {
        for text in ["Pagamento recebido", "PAGTO EFETUADO", "Pagamento de fatura"] {
            XCTAssertEqual(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), 900, "Cartao", text, card: true)]), [1], text)
        }
        XCTAssertTrue(TransferMatcher.transferIDs([c(1, date(2026, 11, 10), 900, "Cartao", "Estorno pagamento recebido", card: true)]).isEmpty)
        XCTAssertTrue(TransferMatcher.isRefund(amount: 900, description: "Estorno pagamento", isCard: true))
        XCTAssertFalse(TransferMatcher.isRefund(amount: -900, description: "Estorno", isCard: true))
    }

    // MARK: - Importador real + FinanceStore

    private func importCSV(_ persistence: PersistenceController, _ rows: String, bank: String, isCard: Bool = false) async throws {
        let importer = TransactionImporter(container: persistence.container)
        let preview = try await importer.preview(data: Data(("Data;Descrição;Valor\n" + rows).utf8), parser: CSVStatementParser(),
                                                 bankName: bank, accountLabel: "1", isCard: isCard)
        try await importer.commit(preview)
    }

    func testAccountAndCardGiveTheSameTotalsInEitherOrder() async throws {
        let account = "05/11/2026;Salário;5000,00\n10/11/2026;Pagamento de fatura;-900,00"
        let card = "03/11/2026;Loja;-600,00\n04/11/2026;Farmácia;-300,00\n10/11/2026;Pagamento recebido;900,00"
        for cardFirst in [false, true] {
            let persistence = PersistenceController(inMemory: true)
            if cardFirst { try await importCSV(persistence, card, bank: "Cartao", isCard: true) }
            try await importCSV(persistence, account, bank: "Conta")
            if !cardFirst { try await importCSV(persistence, card, bank: "Cartao", isCard: true) }
            let store = FinanceStore(context: persistence.container.viewContext)
            let balance = SpendingSummary.monthBalance(store.points, containing: date(2026, 11, 1))
            XCTAssertEqual(balance.income, 5000, "cardFirst: \(cardFirst)")
            XCTAssertEqual(balance.spent, 900, "cardFirst: \(cardFirst)")
            XCTAssertEqual(store.movements.filter(\.isTransfer).count, 2)
        }
    }

    func testManualChoicesSurviveTheNextImport() async throws {
        let persistence = PersistenceController(inMemory: true)
        try await importCSV(persistence, "10/11/2026;Pix enviado;-80,00\n10/11/2026;Mercado;-30,00", bank: "A")
        try await importCSV(persistence, "10/11/2026;Pix recebido;80,00", bank: "B")
        let store = FinanceStore(context: persistence.container.viewContext)
        func movement(_ title: String) throws -> Movement { try XCTUnwrap(store.movements.first { $0.title == title }) }
        XCTAssertTrue(try movement("Pix enviado").isTransfer)
        store.setTransfer(try movement("Pix enviado"), false)
        store.setTransfer(try movement("Mercado"), true)
        try await importCSV(persistence, "11/11/2026;Pix recebido 2;80,00", bank: "C")
        store.reload()
        XCTAssertFalse(try movement("Pix enviado").isTransfer)
        XCTAssertTrue(try movement("Mercado").isTransfer)
        XCTAssertFalse(try movement("Pix recebido").isTransfer, "its pair was unmarked by hand")
    }

    func testCardFlagComesFromOFXAndUpdatesOlderRows() async throws {
        let persistence = PersistenceController(inMemory: true)
        let importer = TransactionImporter(container: persistence.container)
        func preview(_ aggregate: String, _ fitID: String) async throws -> ImportPreview {
            let ofx = "<OFX><CURDEF>BRL\n<\(aggregate)><ACCTID>5555</\(aggregate)>\n<STMTTRN>\n<DTPOSTED>20261103\n<TRNAMT>-10.00\n<FITID>\(fitID)\n<MEMO>LOJA\n</STMTTRN>\n</OFX>"
            return try await importer.preview(data: Data(ofx.utf8), parser: OFXStatementParser(), bankName: "B", accountLabel: "1")
        }
        let bankStatement = try await preview("BANKACCTFROM", "F1")
        XCTAssertFalse(bankStatement.isCard)
        try await importer.commit(bankStatement)
        var known = try await importer.knownAccounts()
        XCTAssertEqual(known, [KnownAccount(bankName: "B", accountLabel: "1")])

        let cardStatement = try await preview("CCACCTFROM", "F2")
        XCTAssertTrue(cardStatement.isCard)
        try await importer.commit(cardStatement)
        known = try await importer.knownAccounts()
        XCTAssertEqual(known, [KnownAccount(bankName: "B", accountLabel: "1", isCard: true)])
        let rows = try persistence.container.viewContext.fetch(NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction"))
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy(\.isCard))
    }

    // MARK: - Migração

    func testV1StoreMigratesKeepingRowsAndKeys() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("v1.sqlite")

        let momd = try XCTUnwrap(Bundle.main.url(forResource: "finup", withExtension: "momd"))
        let v1 = try XCTUnwrap(NSManagedObjectModel(contentsOf: momd.appendingPathComponent("finup.mom")))
        XCTAssertNil(v1.entitiesByName["ImportedTransaction"]?.attributesByName["isTransfer"])
        // Plain objects: the generated class belongs to the current model.
        v1.entities.forEach { $0.managedObjectClassName = "NSManagedObject" }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: v1)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url)
        let writer = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        writer.persistentStoreCoordinator = coordinator
        for (key, amount) in [("k1", "-10.50"), ("k2", "200")] {
            let row = NSEntityDescription.insertNewObject(forEntityName: "ImportedTransaction", into: writer)
            row.setValuesForKeys([
                "id": UUID(), "date": date(2026, 11, 3), "amount": NSDecimalNumber(string: amount), "currencyCode": "BRL",
                "transactionDescription": "Pagamento de fatura", "bankName": "B", "dedupeKey": key,
                "importBatchID": UUID(), "createdAt": Date(),
            ])
        }
        try writer.save()
        try coordinator.remove(store)

        let migrated = PersistenceController(storeURL: url)
        XCTAssertNil(migrated.loadError)
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        request.sortDescriptors = [NSSortDescriptor(key: "dedupeKey", ascending: true)]
        let rows = try migrated.container.viewContext.fetch(request)
        XCTAssertEqual(rows.map(\.dedupeKey), ["k1", "k2"])
        XCTAssertEqual(rows.map { $0.amount?.decimalValue }, [Decimal(string: "-10.5"), 200])
        XCTAssertTrue(rows.allSatisfy { !$0.isTransfer && !$0.transferSetByUser && !$0.isCard })
        for store in migrated.container.persistentStoreCoordinator.persistentStores {
            try migrated.container.persistentStoreCoordinator.remove(store)
        }
    }
}
