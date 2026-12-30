import CoreData
import Foundation
import XCTest
@testable import finup

private final class Secrets: SecretStoring, @unchecked Sendable {
    var data: Data?
    func read() throws -> Data? { data }
    func write(_ data: Data) throws { self.data = data }
    func delete() throws { data = nil }
}

/// The API's `/v1/changes` over a state that evolves.
private final class Server {
    private struct Body: Decodable {
        struct Put: Decodable {
            var banks: [AccountBank]?
            var transactions: [AccountTransaction]?
        }
        var put: Put
    }

    var state: AccountState
    var blocks: [Int] = []
    var bankPuts: [[String]] = []
    /// The write of this block (from 0) fails with a network error.
    var failing: Int?
    var refusing: Set<String> = []

    init(_ state: AccountState) { self.state = state }

    func reply(_ request: URLRequest) throws -> StubSite.Reply {
        switch request.url?.path {
        case "/v1/state":
            return .init(body: String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
        case "/v1/changes":
            if failing == blocks.count {
                failing = nil
                throw URLError(.networkConnectionLost)
            }
            let put = try JSONDecoder().decode(Body.self, from: request.httpBody!).put
            var changes = AccountChanges()
            changes.put.banks = put.banks ?? []
            changes.put.transactions = put.transactions ?? []
            let keys = Set(state.transactions.compactMap(\.dedupeKey))
            let skipped = changes.put.transactions.filter { refusing.contains($0.id) || $0.dedupeKey.map(keys.contains) == true }.map(\.id)
            state = state.applying(changes, skipping: Set(skipped))
            blocks.append(changes.put.transactions.count)
            bankPuts.append(changes.put.banks.map(\.id))
            return .init(body: "{\"skipped\":\(String(decoding: try JSONEncoder().encode(skipped), as: UTF8.self))}")
        default:
            return StubSite.healthy(request)
        }
    }
}

@MainActor
final class LocalUploadTests: XCTestCase {
    private var persistence: PersistenceController!
    private var context: NSManagedObjectContext { persistence.container.viewContext }
    private let cache = AccountCache(url: URL.temporaryDirectory.appending(path: "upload-\(UUID().uuidString)/estado.json"))

    override func setUp() async throws {
        persistence = PersistenceController(inMemory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: cache.url.deletingLastPathComponent())
    }

    private func bank(_ id: String, _ name: String, _ type: AccountBank.Kind = .checking, main: Bool = false) -> AccountBank {
        AccountBank(id: id, name: name, type: type, color: "#0A84FF", initialCents: 0, main: main)
    }

    private func state(_ banks: [AccountBank] = [], _ transactions: [AccountTransaction] = []) -> AccountState {
        AccountState(banks: banks,
                     categories: [AccountCategory(id: "outros", name: "Outros", icon: "dots", color: "#AEAEB2", kind: .both)],
                     transactions: transactions, settings: .init(dailyLimitCents: 0, monthBudgetCents: 0))
    }

    private func day(_ text: String) -> Date {
        try! Date(text, strategy: .iso8601.year().month().day())
    }

    /// A row as the importer would have stored it.
    private func row(_ n: Int, _ cents: Int, _ name: String = "Padaria", date: String = "2026-11-10", bank: String = "Banco X",
                     label: String? = nil, card: Bool = false, transfer: Bool = false, fitid: String? = nil) -> LocalUpload.Row {
        let amount = Decimal(cents) / 100
        return LocalUpload.Row(
            id: String(format: "00000000-0000-0000-0000-%012d", n), date: day(date), amount: amount, description: name,
            bankName: bank, accountLabel: label, isCard: card, isTransfer: transfer, externalIdentifier: fitid,
            dedupeKey: DedupeKey.make(bankName: bank, accountLabel: label, date: day(date), amount: amount,
                                      description: name, externalIdentifier: fitid))
    }

    /// The state after the whole plan is written.
    private func sending(_ rows: [LocalUpload.Row], to mapping: [LocalUpload.Origin: LocalUpload.Target] = [:],
                         on state: AccountState) throws -> AccountState {
        try LocalUpload.blocks(LocalUpload.plan(rows, to: mapping, state: state)).reduce(state) { $0.applying($1) }
    }

    private func assertNothingNew(_ rows: [LocalUpload.Row], on state: AccountState, file: StaticString = #filePath, line: UInt = #line) {
        let plan = LocalUpload.plan(rows, to: [:], state: state)
        XCTAssertEqual(plan.transactions, [], file: file, line: line)
        XCTAssertEqual(plan.banks, [], file: file, line: line)
        XCTAssertEqual(plan.existing.values.reduce(0, +), rows.count, file: file, line: line)
    }

    func testMonthTotalsMatchAndSecondSendAddsNothing() throws {
        let rows = [
            row(1, 500_000, "Salário", date: "2026-10-05"), row(2, -2_500, date: "2026-10-31"),
            row(3, -10_000, "Loja", card: true), row(4, 1_000, "Loja", card: true),
            row(5, -30_000, "Pagamento fatura", transfer: true),
        ]
        let plan = LocalUpload.plan(rows, to: [:], state: state())

        XCTAssertEqual(plan.changedMonths, [])
        XCTAssertEqual(plan.totals, ["2026-10": .init(income: 500_000, spent: 2_500), "2026-11": .init(income: 0, spent: 9_000)])
        XCTAssertEqual(plan.banks.map(\.name), ["Banco X", "Banco X (cartão)"])
        XCTAssertEqual(plan.banks.map(\.type), [.checking, .card])
        XCTAssertEqual(plan.banks.map(\.main), [true, false])
        XCTAssertEqual(plan.transactions.map(\.id), rows.compactMap(\.id))
        XCTAssertEqual(plan, LocalUpload.plan(rows, to: [:], state: state()))

        assertNothingNew(rows, on: try sending(rows, on: state()))
    }

    func testChangingTheMappingAfterSendingDoesNotDuplicate() throws {
        let rows = [row(1, -2_500)]
        let banks = [bank("a", "Outro", main: true), bank("b", "Mais um")]
        let sent = try sending(rows, to: [rows[0].origin: .existing("a")], on: state(banks))
        XCTAssertEqual(LocalUpload.plan(rows, to: [rows[0].origin: .existing("b")], state: sent).transactions, [])
    }

    func testSuggestionsAndTotalsWarningForCardSentToAnAccount() {
        let banks = [bank("c", "ITAU", main: true), bank("k", "Itaú", .card)]
        let rows = [row(1, -100, bank: "Itaú"), row(2, -100, bank: "Itaú", card: true), row(3, 1_000, "Loja", bank: "Nu", card: true)]
        let origins = LocalUpload.origins(rows, state: state(banks))

        XCTAssertEqual(origins.map(\.title), ["Itaú", "Itaú (cartão)", "Nu (cartão)"])
        XCTAssertEqual(origins.map(\.count), [1, 1, 1])
        XCTAssertEqual(origins[0].suggestion, .existing("c"))
        XCTAssertEqual(origins[1].suggestion, .existing("k"))
        guard case let .new(new) = origins[2].suggestion else { return XCTFail("expected a new bank") }
        XCTAssertEqual(new.type, .card)

        // A card credit is a refund on the card and income anywhere else.
        let plan = LocalUpload.plan(rows, to: [rows[2].origin: .existing("c")], state: state(banks))
        XCTAssertEqual(plan.changedMonths, [.init(month: "2026-11", phone: .init(income: 0, spent: -800),
                                                  account: .init(income: 1_000, spent: 200))])
    }

    private func there(_ rows: [LocalUpload.Row], in bankId: String) -> [AccountTransaction] {
        rows.map {
            AccountTransaction(id: "site-\($0.id!)", date: $0.date!.formatted(.iso8601.year().month().day()), name: $0.description,
                               categoryId: "outros", bankId: bankId, cents: AccountImport.cents($0.amount), source: .imported,
                               isTransfer: false, transferSetByUser: false, dedupeKey: "site-\($0.id!)")
        }
    }

    func testBankUnderAnotherNameIsSuggestedByContent() {
        let rows = (1...4).map { row($0, -100 * $0, bank: "Nubank") }
        let site = state([bank("same", "Nubank"), bank("nu", "Nu")], there(rows, in: "nu"))
        XCTAssertEqual(LocalUpload.origins(rows, state: site)[0].suggestion, .existing("nu"))
        assertNothingNew(rows, on: site)
    }

    func testTwoCoincidencesDoNotBeatTheName() {
        let rows = (1...4).map { row($0, -100 * $0, bank: "Nubank") }
        let banks = [bank("same", "Nubank"), bank("nu", "Nu")]
        let two = state(banks, there(Array(rows.prefix(2)), in: "nu"))
        XCTAssertEqual(LocalUpload.origins(rows, state: two)[0].suggestion, .existing("same"))
        // One movement on the site counts once, however many rows repeat it.
        let repeated = (1...4).map { row($0, -100, bank: "Nubank") }
        let one = state(banks, there([repeated[0]], in: "nu"))
        XCTAssertEqual(LocalUpload.origins(repeated, state: one)[0].suggestion, .existing("same"))
    }

    func testCardGoesToTheCardBankThatHasItsContent() {
        let rows = (1...3).map { row($0, -100 * $0, bank: "Nubank", card: true) }
        let site = state([bank("a", "Nubank"), bank("k", "Nubank Cartão", .card)], there(rows, in: "k"))
        XCTAssertEqual(LocalUpload.origins(rows, state: site)[0].suggestion, .existing("k"))
        assertNothingNew(rows, on: site)
    }

    func testStatementImportedOnBothAppearsOnce() async throws {
        func ofx(_ ids: Bool) -> String {
            let items = [("20261103", "-8.00", "A", "Café"), ("20261103", "-8.00", "B", "Café"), ("20261104", "-40.00", "C", "Loja")]
            return "OFXHEADER:100\n<OFX><BANKTRANLIST>" + items.map {
                "<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>\($0.0)<TRNAMT>\($0.1)\(ids ? "<FITID>\($0.2)" : "")<MEMO>\($0.3)</STMTTRN>"
            }.joined() + "</BANKTRANLIST></OFX>"
        }
        let csv = "Data;Descrição;Valor\n03/11/2026;Cafe;-8,00\n03/11/2026;Cafe;-8,00\n04/11/2026;Loja;-40,00\n"
        let files: [(String, any StatementParser)] = [(ofx(true), OFXStatementParser()), (ofx(false), OFXStatementParser()),
                                                      (csv, CSVStatementParser())]
        for (file, parser) in files {
            for inverted in [false, true] {
                persistence = PersistenceController(inMemory: true)
                let importer = TransactionImporter(container: persistence.container)
                var preview = try await importer.preview(data: Data(file.utf8), parser: parser, bankName: "Banco X", accountLabel: "1")
                preview.inverted = inverted
                try await importer.commit(preview)
                let rows = try LocalUpload.read(context)
                XCTAssertEqual(rows.count, 3)

                var site = state([bank("x", "Banco X", main: true)])
                site.transactions = AccountImport.plan(site, bankId: "x", transactions: try parser.parse(data: Data(file.utf8)).transactions,
                                                       inverted: inverted).rows
                XCTAssertEqual(site.transactions.count, 3)
                // Matched by key alone: a different name on the site changes nothing.
                for i in site.transactions.indices { site.transactions[i].name = "editado \(i)" }
                assertNothingNew(rows, on: site)

                // And sent from here first, the site's import of the same file adds nothing.
                let empty = state([bank("x", "Banco X", main: true)])
                let sent = try sending(rows, on: empty)
                XCTAssertEqual(AccountImport.plan(sent, bankId: "x", transactions: try parser.parse(data: Data(file.utf8)).transactions,
                                                  inverted: inverted).rows, [])
            }
        }
    }

    func testVoiceAndTypedEntriesAreRecognized() throws {
        func voice(_ n: Int, _ name: String) -> LocalUpload.Row {
            var item = row(n, -1_200, name, bank: VoiceBatchConstants.bankName, fitid: "v\(n)")
            item.isVoice = true
            return item
        }
        func typed(_ id: String, _ name: String) -> AccountTransaction {
            AccountTransaction(id: id, date: "2026-11-10", name: name, categoryId: "outros", bankId: "b", cents: -1_200,
                               source: .manual, isTransfer: false, transferSetByUser: false, dedupeKey: nil)
        }
        // Spoken here and typed there; imported here and typed there under another bank.
        let rows = [voice(1, "Almoço  de hoje"), row(2, -1_200, "Farmácia"), voice(3, "Uber")]
        let plan = LocalUpload.plan(rows, to: [:], state: state(
            [bank("a", "Banco X", main: true), bank("b", "Outro")], [typed("t1", "almoco de hoje"), typed("t2", "farmacia")]))

        XCTAssertEqual(plan.existing, [.voice: 1, rows[1].origin: 1])
        XCTAssertEqual(plan.transactions.map(\.name), ["Uber"])
        XCTAssertEqual(plan.transactions[0].source, .manual)
        XCTAssertNil(plan.transactions[0].dedupeKey)
        XCTAssertEqual(plan.transactions[0].bankId, "a")
    }

    func testTwoAccountsInOneBankLoseNothing() throws {
        for fitid in [nil, "F1", String(repeating: "f", count: 300)] as [String?] {
            let rows = [row(1, -800, label: "1", fitid: fitid), row(2, -800, label: "2", fitid: fitid)]
            let sent = try sending(rows, on: state())
            XCTAssertEqual(sent.banks.count, 2)
            let one = bank("x", "Banco X", main: true)
            let both = Dictionary(uniqueKeysWithValues: rows.map { ($0.origin, LocalUpload.Target.existing("x")) })
            let plan = LocalUpload.plan(rows, to: both, state: state([one]))
            let keys = plan.transactions.compactMap(\.dedupeKey)
            XCTAssertEqual(Set(keys).count, 2)
            XCTAssertTrue(keys.allSatisfy { $0.utf16.count <= 200 })
            assertNothingNew(rows, on: try sending(rows, to: both, on: state([one])))
        }
    }

    func testTwoDigitYearAndLatin1AreFixedOnlyOnTheWayOut() {
        let old = row(1, -500, "Caf\u{96}extra \u{80}", date: "0025-02-05")
        let plan = LocalUpload.plan([old], to: [old.origin: .existing("x")], state: state([bank("x", "Banco X", main: true)]))
        XCTAssertEqual(plan.transactions[0].date, "2025-02-05")
        XCTAssertEqual(plan.transactions[0].name, "Caf–extra €")
        XCTAssertEqual(plan.transactions[0].dedupeKey, AccountImport.baseKey(
            bankId: "x", date: "2025-02-05", cents: -500, description: "Caf–extra €", externalIdentifier: nil))
        XCTAssertEqual(plan.changedMonths, [])
        XCTAssertEqual(LocalUpload.plan([row(2, -1, "")], to: [:], state: state()).transactions[0].name, "Sem descrição")
    }

    func testMarksSurviveTheNextImport() throws {
        let one = bank("x", "Banco X", main: true)
        let rows = [
            // Marked between two accounts that become one bank: the rule would unmark.
            row(1, -5_000, "Pix", label: "1", transfer: true), row(2, 5_000, "Pix", label: "2", transfer: true),
            // Not marked here although the rule would pair them.
            row(3, -700, "Pix", date: "2026-11-20"), row(4, 700, "Pix", date: "2026-11-20", bank: "Outro"),
        ]
        let mapping = [rows[0].origin: LocalUpload.Target.existing("x"), rows[1].origin: .existing("x")]
        let sent = try sending(rows, to: mapping, on: state([one]))
        XCTAssertEqual(AccountRules.transferChanges(sent), [])
        XCTAssertEqual(sent.transactions.map(\.isTransfer), [true, true, false, false])
        XCTAssertEqual(sent.transactions.prefix(2).map(\.transferSetByUser), [true, true])
        XCTAssertEqual(LocalUpload.plan(rows, to: mapping, state: state([one])).changedMonths, [])

        // A movement already in the account is not pulled into a pair by a new one.
        let there = AccountTransaction(id: "t", date: "2026-11-10", name: "Recebido", categoryId: "outros", bankId: "o",
                                       cents: 900, source: .imported, isTransfer: false, transferSetByUser: false, dedupeKey: "k")
        let joined = try sending([row(5, -900, "Pix")], on: state([one, bank("o", "Outro")], [there]))
        XCTAssertEqual(AccountRules.transferChanges(joined), [])
        XCTAssertTrue(joined.transactions[1].transferSetByUser)
    }

    func testIncompleteRowsAreCounted() {
        var lost = row(2, -100)
        lost.id = nil
        let plan = LocalUpload.plan([row(1, -100), lost], to: [:], state: state())
        XCTAssertEqual(plan.incomplete, 1)
        XCTAssertEqual(plan.transactions.count, 1)
    }

    private func signedIn(_ server: Server) async throws -> Account {
        let account = Account(api: AccountAPI(session: StubSite(server.reply)), keychain: Secrets(), cache: cache)
        try await account.signIn(site: "finup.example.com", email: "a@example.com", password: "senha-sintetica")
        return account
    }

    private func many(_ count: Int) -> [LocalUpload.Row] {
        (0..<count).map { row($0, -100 - $0, "Compra \($0)") }
    }

    func testStoppingMidwayAndSendingAgainCompletesWithoutDuplicates() async throws {
        let rows = many(2_300)
        let server = Server(state())
        server.failing = 1
        let account = try await signedIn(server)

        do {
            _ = try await LocalUpload.send(rows, to: [:], account: account)
            XCTFail("expected the network error")
        } catch {
            XCTAssertNotNil(error as? AccountError)
        }
        XCTAssertEqual(server.state.transactions.count, 1_000)

        var steps: [[Int]] = []
        let result = try await LocalUpload.send(rows, to: [:], account: account) { steps.append([$0, $1]) }
        XCTAssertEqual(result, .init(sent: 1_300))
        XCTAssertEqual(steps, [[1_000, 1_300], [1_300, 1_300]])
        XCTAssertEqual(server.blocks, [1_000, 1_000, 300])
        XCTAssertEqual(server.bankPuts.map(\.count), [1, 0, 0])
        XCTAssertEqual(server.state.banks.count, 1)
        XCTAssertEqual(server.state.transactions.map(\.id), rows.compactMap(\.id))
        let again = try await LocalUpload.send(rows, to: [:], account: account)
        XCTAssertEqual(again, .init())
        XCTAssertEqual(server.blocks.count, 3)
    }

    func testRefusedRowsAreTriedAgainOnceAndCounted() async throws {
        let rows = many(3)
        let server = Server(state())
        server.refusing = [rows[1].id!]
        let result = try await LocalUpload.send(rows, to: [:], account: try await signedIn(server))
        XCTAssertEqual(result, .init(sent: 2, refused: 1))
        XCTAssertEqual(server.blocks, [3, 1])
    }

    func testCoreDataIsUntouchedBySending() async throws {
        let importer = TransactionImporter(container: persistence.container)
        let csv = "Data;Descrição;Valor\n03/11/2026;Cafe;-8,00\n03/11/2026;Cafe;-8,00\n"
        try await importer.commit(try await importer.preview(data: Data(csv.utf8), parser: CSVStatementParser(),
                                                             bankName: "Banco X", accountLabel: nil))
        let before = try LocalUpload.read(context)
        let result = try await LocalUpload.send(before, to: [:], account: try await signedIn(Server(state())))
        XCTAssertEqual(result.sent, 2)
        XCTAssertEqual(try LocalUpload.read(context), before)
        XCTAssertFalse(context.hasChanges)
    }

    func testBlocksStayWithinTheAPILimits() throws {
        // Worst case: every character escaped in the body.
        let rows = (0..<1_500).map { row($0, -1, String(repeating: "\u{1}", count: 200)) }
        let blocks = try LocalUpload.blocks(LocalUpload.plan(rows, to: [:], state: state()))
        XCTAssertEqual(blocks.map(\.put.transactions.count).reduce(0, +), 1_500)
        for block in blocks {
            XCTAssertLessThanOrEqual(block.put.transactions.count, 1_000)
            XCTAssertLessThanOrEqual(try block.body().count, AccountImport.maxBodyBytes)
        }
        XCTAssertEqual(blocks.map(\.put.banks.count).reduce(0, +), 1)
        XCTAssertEqual(blocks[0].put.banks.count, 1)
    }

    func testTwentyThousandRowsPlanInSeconds() {
        let start = day("2024-01-01")
        let rows = (0..<20_000).map { n -> LocalUpload.Row in
            let date = start.addingTimeInterval(Double(n / 20) * 86_400).formatted(.iso8601.year().month().day())
            return row(n, n % 2 == 0 ? -(100 + n % 500) : 100 + (n - 1) % 500, "Compra \(n)", date: date, bank: "Banco \(n % 3)")
        }
        let began = Date()
        let plan = LocalUpload.plan(rows, to: [:], state: state())
        XCTAssertEqual(plan.transactions.count, 20_000)
        XCTAssertLessThan(Date().timeIntervalSince(began), 20)
        let again = Date()
        XCTAssertEqual(LocalUpload.plan(rows, to: [:], state: state([], [])), plan)
        let sent = state(plan.banks, plan.transactions)
        XCTAssertEqual(LocalUpload.plan(rows, to: [:], state: sent).transactions.count, 0)
        print("LocalUpload 20k: \(again.timeIntervalSince(began))s, replan+resend \(Date().timeIntervalSince(again))s")
    }
}
