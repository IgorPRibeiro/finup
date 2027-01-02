import XCTest
import CoreData
@testable import finup

/// Regressions for the security audit of f5d7786 (one test per finding).
@MainActor
final class ImportHardeningTests: XCTestCase {
    private var persistence: PersistenceController!

    override func setUp() {
        super.setUp()
        persistence = PersistenceController(inMemory: true)
    }

    override func tearDown() {
        persistence = nil
        super.tearDown()
    }

    private var importer: TransactionImporter { TransactionImporter(container: persistence.container) }

    private func csv(_ body: String) -> Data { Data(("Data;Descrição;Valor\n" + body).utf8) }

    private func assertImportError(_ expected: StatementImportError, _ body: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? StatementImportError, expected, line: line) }
    }

    private func ofx(_ transactions: String, header: String = "") -> Data {
        Data("\(header)<OFX><CURDEF>BRL\n<BANKTRANLIST>\n\(transactions)</BANKTRANLIST></OFX>".utf8)
    }

    private func ofxTransaction(date: String = "20260203", amount: String = "-10.00", fitID: String = "F1", extra: String = "") -> String {
        "<STMTTRN>\n<DTPOSTED>\(date)\n<TRNAMT>\(amount)\n<FITID>\(fitID)\n<MEMO>LOJA\n\(extra)</STMTTRN>\n"
    }

    // MARK: 6 — dates

    func testTwoDigitYearIsReadAsThisCenturyNotYear25() throws {
        let rows = try CSVStatementParser().parse(data: csv("05/02/26;Loja;-1,00")).transactions
        XCTAssertEqual(rows.first?.date, try DateInterval.month(year: 2026, month: 2).start.addingTimeInterval(4 * 86_400))
    }

    func testImplausibleDatesAreRejectedWithLineNumber() {
        assertImportError(.dateOutOfRange(line: 3)) { _ = try CSVStatementParser().parse(data: csv("05/02/2026;Ok;-1,00\n05/02/0025;Loja;-1,00")) }
        assertImportError(.dateOutOfRange(line: 1)) { _ = try OFXStatementParser().parse(data: ofx(ofxTransaction(date: "19991231"))) }
    }

    // MARK: 7 — currency

    func testEveryCurrencyDeclarationMustBeBRL() {
        assertImportError(.unsupportedCurrency("USD")) {
            _ = try OFXStatementParser().parse(data: ofx(ofxTransaction(extra: "<CURRENCY><CURRATE>5.1<CURSYM>USD</CURRENCY>\n")))
        }
        assertImportError(.unsupportedCurrency("EUR")) {
            _ = try OFXStatementParser().parse(data: ofx("<STMTRS><CURDEF>EUR\n" + ofxTransaction()))
        }
    }

    // MARK: 9 — accounts

    func testSingleAccountIsExposedAndMixedAccountsAreRejected() throws {
        let account = "<BANKACCTFROM><BANKID>0341<BRANCHID>1234<ACCTID>98765-4</BANKACCTFROM>\n"
        let statement = try OFXStatementParser().parse(data: ofx(account + ofxTransaction()))
        XCTAssertEqual(statement.account, StatementAccount(bankID: "0341", branchID: "1234", accountID: "98765-4"))

        let other = "<BANKACCTFROM><BANKID>0341<ACCTID>11111-1</BANKACCTFROM>\n"
        assertImportError(.multipleAccounts) { _ = try OFXStatementParser().parse(data: ofx(account + ofxTransaction() + other + ofxTransaction(fitID: "F2"))) }
    }

    func testPreviewCarriesSourceAccount() async throws {
        let data = ofx("<CCACCTFROM><ACCTID>5555</CCACCTFROM>\n" + ofxTransaction())
        let preview = try await importer.preview(data: data, parser: OFXStatementParser(), bankName: "B", accountLabel: "c")
        XCTAssertEqual(preview.sourceAccount?.accountID, "5555")
    }

    // MARK: 11 — amounts

    func testAmountsAreCappedAt13IntegerDigits() throws {
        XCTAssertEqual(try CSVStatementParser().parse(data: csv("05/02/2026;Ok;-1.234.567.890.123,45")).transactions.first?.amount,
                       Decimal(string: "-1234567890123.45"))
        assertImportError(.invalidRow(line: 2, field: .amount)) { _ = try CSVStatementParser().parse(data: csv("05/02/2026;Big;12345678901234,00")) }
        assertImportError(.invalidRow(line: 1, field: .amount)) { _ = try OFXStatementParser().parse(data: ofx(ofxTransaction(amount: "99999999999999.00"))) }
    }

    // MARK: 15 / 18 — one-pass CSV, errors without raw content

    func testQuotedLineBreaksStayInOneFieldAndLineNumbersFollowTheFile() throws {
        let rows = try CSVStatementParser().parse(data: csv("05/02/2026;\"Loja\nCentro\";-1,00")).transactions
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.description, "Loja\nCentro")
        assertImportError(.invalidRow(line: 4, field: .amount)) {
            _ = try CSVStatementParser().parse(data: csv("05/02/2026;\"Loja\nCentro\";-1,00\n06/02/2026;SEGREDO;xyz"))
        }
    }

    func testErrorMessagesNeverEchoFileContents() {
        XCTAssertThrowsError(try CSVStatementParser().parse(data: csv("05/02/2026;SEGREDO;xyz"))) { error in
            XCTAssertFalse(StatementImportCoordinator.describe(error).contains("SEGREDO"))
            XCTAssertFalse(StatementImportCoordinator.describe(error).contains("xyz"))
        }
    }

    // MARK: 2 — size limits

    func testOversizedInputsAreRejectedBeforeParsing() async {
        do {
            _ = try await importer.preview(data: Data(count: StatementLimits.maxFileBytes + 1), parser: CSVStatementParser(), bankName: "B", accountLabel: nil)
            XCTFail("expected fileTooLarge")
        } catch {
            XCTAssertEqual(error as? StatementImportError, .fileTooLarge(maxBytes: StatementLimits.maxFileBytes))
        }
        assertImportError(.tooManyTransactions(max: StatementLimits.maxTransactions)) {
            _ = try OFXStatementParser().parse(data: Data(String(repeating: "<STMTTRN>", count: StatementLimits.maxTransactions + 1).utf8))
        }
    }

    func testPreviewFromFileURLDetectsFormat() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("extrato.csv")
        try csv("05/02/2026;Loja;-1,00").write(to: file)

        let preview = try await importer.preview(fileURL: file, bankName: "B", accountLabel: "c")
        XCTAssertEqual(preview.transactionsToImport.count, 1)
        do {
            _ = try await importer.preview(fileURL: folder.appendingPathComponent("x.pdf"), bankName: "B", accountLabel: nil)
            XCTFail("expected unsupportedFormat")
        } catch {
            XCTAssertEqual(error as? StatementImportError, .unsupportedFormat)
        }
    }

    // MARK: 12 / 17 — background commit, batched lookups, progress

    func testLargeImportIsBatchedAndReimportIsFullyDeduplicated() async throws {
        let body = (1...1_200).map { "05/02/2026;Compra \($0);-\($0),00" }.joined(separator: "\n")
        let stages = StageRecorder()
        let first = try await importer.preview(data: csv(body), parser: CSVStatementParser(), bankName: "B", accountLabel: "c")
        let inserted = try await importer.commit(first, progress: { stages.append($0) })
        XCTAssertEqual(inserted, 1_200)
        XCTAssertEqual(stages.values.last, .saving(1))

        let again = try await importer.preview(data: csv(body), parser: CSVStatementParser(), bankName: "B", accountLabel: "c")
        XCTAssertEqual(again.duplicatesSkipped.count, 1_200)
        XCTAssertTrue(again.transactionsToImport.isEmpty)
        let known = try await importer.knownAccounts()
        XCTAssertEqual(known, [KnownAccount(bankName: "B", accountLabel: "c")])
    }

    // MARK: 8 — encoding (keys of already-imported rows must not change)

    /// "Café – Pão" in CP1252: 0xE9 é, 0x96 en dash, 0xE3 ã.
    private let cp1252Body = Data("Data;Descricao;Valor\n05/02/2026;Caf".utf8) + Data([0xE9, 0x20, 0x96, 0x20]) + Data("P".utf8) + Data([0xE3]) + Data("o;-1,00".utf8)

    func testCP1252IsDecodedAndBinaryFilesRejected() throws {
        XCTAssertEqual(try CSVStatementParser().parse(data: cp1252Body).transactions.first?.description, "Café – Pão")
        assertImportError(.binaryFile) { _ = try CSVStatementParser().parse(data: csv("05/02/2026;A\0B;-1,00")) }
        let utf16 = Data([0xFF, 0xFE]) + "Data;Descrição;Valor\n05/02/2026;Pão;-1,00".data(using: .utf16LittleEndian)!
        XCTAssertEqual(try CSVStatementParser().parse(data: utf16).transactions.first?.description, "Pão")
    }

    func testOFXDeclaredLatin1IsHonored() throws {
        let header = "OFXHEADER:100\nCHARSET:ISO-8859-1\n"
        let data = Data(header.utf8) + ofx(ofxTransaction()).replacingLOJA(with: [0x96])
        XCTAssertEqual(try OFXStatementParser().parse(data: data).transactions.first?.description, "\u{96}")
    }

    func testUTF8AndPlainLatin1DescriptionsAreDecodedExactlyAsBefore() throws {
        let utf8 = Data("\u{FEFF}Data;Descrição;Valor\n05/02/2026;Padaria São João;-1,00".utf8)
        XCTAssertEqual(try CSVStatementParser().parse(data: utf8).transactions.first?.description, "Padaria São João")
        // Non-UTF-8 without bytes 0x80–0x9F: CP1252 and the old ISO-8859-1 decoding agree byte for byte.
        let latin1 = "Data;Descrição;Valor\n05/02/2026;Padaria São João;-1,00".data(using: .isoLatin1)!
        let old = String(data: latin1, encoding: .isoLatin1)!.components(separatedBy: "\n")[1].components(separatedBy: ";")[1]
        XCTAssertEqual(try CSVStatementParser().parse(data: latin1).transactions.first?.description, old)
        XCTAssertNil(DedupeKey.legacyLatin1Description(old))
    }

    // Expected fields from parseStatement in web/src/lib/import on the same synthetic bytes (#76).
    func testCP1252KeepsItsPunctuationAlongsideUnassignedBytes() throws {
        let bytes = Data([0x81, 0x8D, 0x8F, 0x90, 0x9D, 0x96, 0x80])
        let data = Data("Date;Description;Amount\n05/02/2026;A".utf8) + bytes + Data("B;-1".utf8)
        let row = try XCTUnwrap(CSVStatementParser().parse(data: data).transactions.first)
        XCTAssertEqual(row.description, "A\u{81}\u{8D}\u{8F}\u{90}\u{9D}–€B")
    }

    func testCSVUsesWebSeparatorsAndTrimming() throws {
        let header = "Date;Description;Amount;Id\r\n"
        let text = header + [
            "05/02/2026;A\u{2028}B\u{B}C\u{85}D;-1;",
            "05/02/2026;\"\r\nPadaria\n\";\"\r-1\n\";\"\n42\r\n\"",
            "05/02/2026;\u{200B}Loja\u{200B};-1;",
            "05/02/2026;\u{301}Cafe;-1;",
            "05/02/2026;\"\rA\r\nB\n\";-1;",
        ].joined(separator: "\r\n")
        let rows = try CSVStatementParser().parse(data: Data(text.utf8)).transactions
        XCTAssertEqual(rows.map(\.description), ["A\u{2028}B\u{B}C\u{85}D", "Padaria", "\u{200B}Loja\u{200B}", "\u{301}Cafe", "A\r\nB"])
        XCTAssertEqual(rows.map(\.externalIdentifier), [nil, "42", nil, nil, nil])
        XCTAssertEqual(rows.map(\.amount), Array(repeating: -1, count: 5))
        assertImportError(.invalidRow(line: 16, field: .amount)) {
            _ = try CSVStatementParser().parse(data: Data((text + "\r\n05/02/2026;Bad;xyz;").utf8))
        }
    }

    func testOFXTagCanBeFollowedByACombiningMark() throws {
        let body = "<STMTTRN><DTPOSTED>20260205<TRNAMT>-1<NAME>\u{301}Cafe<MEMO>\u{301}Teste<FITID>\u{301}A"
        let row = try XCTUnwrap(OFXStatementParser().parse(data: ofx(body)).transactions.first)
        XCTAssertEqual(row.description, "\u{301}Cafe - \u{301}Teste")
        XCTAssertEqual(row.externalIdentifier, "\u{301}A")
        let blank = body.replacingOccurrences(of: "<FITID>\u{301}A", with: "<FITID>\t")
        XCTAssertNil(try OFXStatementParser().parse(data: ofx(blank)).transactions.first?.externalIdentifier)
    }

    func testPreviouslyImportedTextStillMatchesWithoutRewritingTheKey() async throws {
        struct Previous: StatementParser {
            let row: ParsedTransaction
            func parse(data: Data) throws -> ParsedStatement { ParsedStatement(transactions: [row], account: nil) }
        }
        let date = try DateInterval.month(year: 2026, month: 2).start.addingTimeInterval(4 * 86_400)
        let header = Data("Date;Description;Amount;Id\n05/02/2026;".utf8)
        let samples: [(StatementParser, Data, String, String?)] = [
            (CSVStatementParser(), header + Data([0x81]) + Data(";-1;id".utf8) + Data([0x96]), "\u{81}", "id\u{96}"),
            (CSVStatementParser(), header + Data([0x81, 0x96]) + Data(";-1;".utf8), "\u{81}\u{96}", nil),
            (CSVStatementParser(), header + Data("Loja;-1;\"\n42\r\n\"".utf8), "Loja", "\n42\r\n"),
            (CSVStatementParser(), header + Data("\u{200B};-1;".utf8), "Lançamento sem descrição", nil),
            (OFXStatementParser(), ofx("<STMTTRN><DTPOSTED>20260205<TRNAMT>-1<NAME>\u{301}Cafe<MEMO>Loja"), "Loja", nil),
        ]
        var stored = Set<String>()
        for (index, sample) in samples.enumerated() {
            let (parser, data, description, id) = sample
            let bank = "B\(index)"
            let row = ParsedTransaction(date: date, amount: -1, description: description, externalIdentifier: id, rawLine: "")
            let previous = try await importer.preview(data: Data(), parser: Previous(row: row), bankName: bank, accountLabel: nil)
            try await importer.commit(previous)
            stored.insert(DedupeKey.make(bankName: bank, accountLabel: nil, date: date, amount: -1, description: description, externalIdentifier: id))
            let again = try await importer.preview(data: data, parser: parser, bankName: bank, accountLabel: nil)
            XCTAssertEqual(again.duplicatesSkipped.count, 1, bank)
            let inserted = try await importer.commit(again)
            XCTAssertEqual(inserted, 0, bank)
        }
        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        XCTAssertEqual(Set(try persistence.container.viewContext.fetch(request).compactMap(\.dedupeKey)), stored)
    }

    func testRowImportedWithOldLatin1DecodingIsStillADuplicate() async throws {
        // What the pre-CP1252 parser produced for `cp1252Body`, stored under its old key.
        let oldDescription = String(data: Data("Caf".utf8) + Data([0xE9, 0x20, 0x96, 0x20]) + Data("P".utf8) + Data([0xE3]) + Data("o".utf8), encoding: .isoLatin1)!
        let date = try DateInterval.month(year: 2026, month: 2).start.addingTimeInterval(4 * 86_400)
        struct Stub: StatementParser {
            let row: ParsedTransaction
            func parse(data: Data) throws -> ParsedStatement { ParsedStatement(transactions: [row], account: nil) }
        }
        let legacyRow = ParsedTransaction(date: date, amount: -1, description: oldDescription, externalIdentifier: nil, rawLine: "")
        let old = try await importer.preview(data: Data(), parser: Stub(row: legacyRow), bankName: "B", accountLabel: "c")
        try await importer.commit(old)
        let storedKey = DedupeKey.make(bankName: "B", accountLabel: "c", date: date, amount: -1, description: oldDescription, externalIdentifier: nil)

        let again = try await importer.preview(data: cp1252Body, parser: CSVStatementParser(), bankName: "B", accountLabel: "c")
        XCTAssertEqual(again.transactionsToImport.count, 0)
        XCTAssertEqual(again.duplicatesSkipped.count, 1)
        let inserted = try await importer.commit(again)
        XCTAssertEqual(inserted, 0)

        let keys = try persistence.container.viewContext.fetch(NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")).map(\.dedupeKey)
        XCTAssertEqual(keys, [storedKey], "the stored key is never rewritten")
    }

    // MARK: review follow-ups

    func testTransferCounterpartAccountIsNotASecondAccount() throws {
        let account = "<BANKACCTFROM><BANKID>0341<ACCTID>98765-4</BANKACCTFROM>\n"
        let transfer = ofxTransaction(extra: "<BANKACCTTO><BANKID>0001<ACCTID>11111-1</BANKACCTTO>\n")
        XCTAssertEqual(try OFXStatementParser().parse(data: ofx(account + transfer)).account?.accountID, "98765-4")
    }

    func testOriginalCurrencyOfConvertedPurchaseIsAccepted() throws {
        let purchase = ofxTransaction(extra: "<ORIGCURRENCY><CURRATE>5.1<CURSYM>USD</ORIGCURRENCY>\n")
        XCTAssertEqual(try OFXStatementParser().parse(data: ofx(purchase)).transactions.count, 1)
    }

    func testSemicolonIsDetectedAfterLeadingBlankLines() throws {
        let data = Data("\n  \nData;Descrição;Valor\n05/02/2026;Loja;-1,00".utf8)
        XCTAssertEqual(try CSVStatementParser().parse(data: data).transactions.count, 1)
    }

    func testRowStoredWithBuggyYear0025IsStillADuplicate() async throws {
        // The old parser stored "05/02/25" as 0025-02-05; that key must keep matching.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let buggyDate = calendar.date(from: DateComponents(year: 25, month: 2, day: 5))!
        let key = DedupeKey.make(bankName: "B", accountLabel: "c", date: buggyDate, amount: -1, description: "Loja", externalIdentifier: nil)
        let context = persistence.container.viewContext
        let old = ImportedTransaction(context: context)
        old.id = UUID(); old.date = buggyDate; old.amount = -1; old.transactionDescription = "Loja"; old.bankName = "B"
        old.accountLabel = "c"; old.dedupeKey = key; old.importBatchID = UUID(); old.createdAt = Date()
        XCTAssertNil(persistence.saveContext())

        let again = try await importer.preview(data: csv("05/02/25;Loja;-1,00"), parser: CSVStatementParser(), bankName: "B", accountLabel: "c")
        XCTAssertEqual(again.duplicatesSkipped.count, 1)
        XCTAssertTrue(again.transactionsToImport.isEmpty)
    }

    func testImportFailsCleanlyWithoutAStore() async throws {
        let empty = NSPersistentContainer(name: "finup", managedObjectModel: persistence.container.managedObjectModel)
        do {
            _ = try await TransactionImporter(container: empty).preview(data: csv("05/02/2026;Loja;-1,00"), parser: CSVStatementParser(), bankName: "B", accountLabel: nil)
            XCTFail("expected storeUnavailable")
        } catch {
            XCTAssertEqual(error as? StatementImportError, .storeUnavailable)
        }
    }

    // MARK: 1 / 3 / 4 / 5 — store

    func testDiskStoreIsProtectedAndExcludedFromBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.sqlite")
        let disk = PersistenceController(storeURL: url)
        XCTAssertNil(disk.loadError)
        let option = disk.container.persistentStoreDescriptions.first?.options[NSPersistentStoreFileProtectionKey] as? FileProtectionType
        XCTAssertEqual(option, .complete)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        if let protection = try FileManager.default.attributesOfItem(atPath: url.path)[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .complete)
        }
        for store in disk.container.persistentStoreCoordinator.persistentStores {
            try disk.container.persistentStoreCoordinator.remove(store)
        }
    }

    func testUnopenableStoreReportsErrorInsteadOfCrashing() {
        // A regular file where the store's folder should be: the store cannot be created.
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(FileManager.default.createFile(atPath: blocker.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: blocker) }
        let broken = PersistenceController(storeURL: blocker.appendingPathComponent("test.sqlite"))
        XCTAssertNotNil(broken.loadError)
        broken.loadStores()
        XCTAssertNotNil(broken.loadError, "retry keeps reporting, never deletes or recreates")
    }

    func testFailedSaveRollsBackInsteadOfCrashing() {
        let context = persistence.container.viewContext
        _ = ImportedTransaction(context: context) // missing required fields
        XCTAssertNotNil(persistence.saveContext())
        XCTAssertFalse(context.hasChanges)
    }
}

private final class StageRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stages: [ImportStage] = []
    var values: [ImportStage] { lock.withLock { stages } }
    func append(_ stage: ImportStage) { lock.withLock { stages.append(stage) } }
}

private extension Data {
    func replacingLOJA(with bytes: [UInt8]) -> Data {
        guard let range = range(of: Data("LOJA".utf8)) else { return self }
        var copy = self
        copy.replaceSubrange(range, with: bytes)
        return copy
    }
}
