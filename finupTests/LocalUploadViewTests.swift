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

/// Holds every plan until the test lets it go, to finish them out of order.
private actor Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var count: Int { waiting.count }
    func wait() async { await withCheckedContinuation { waiting.append($0) } }
    func open(_ index: Int) { waiting.remove(at: index).resume() }
}

@MainActor
final class LocalUploadViewTests: XCTestCase {
    private var persistence: PersistenceController!
    private var context: NSManagedObjectContext { persistence.container.viewContext }
    private let cache = AccountCache(url: URL.temporaryDirectory.appending(path: "upload-ui-\(UUID().uuidString)/estado.json"))
    private let suite = "upload-ui-\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var state = AccountState(
        banks: [], categories: [AccountCategory(id: "outros", name: "Outros", icon: "dots", color: "#AEAEB2", kind: .both)],
        transactions: [], settings: .init(dailyLimitCents: 0, monthBudgetCents: 0))
    private var writeFails = false
    private var refuses = false
    /// The next write is stored but its answer never arrives.
    private var losesReply = false

    override func setUp() async throws {
        persistence = PersistenceController(inMemory: true)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: cache.url.deletingLastPathComponent())
    }

    private func add(_ name: String, createdAt: TimeInterval) throws {
        let row = ImportedTransaction(context: context)
        row.id = UUID()
        row.importBatchID = UUID()
        row.date = Date(timeIntervalSince1970: 1_790_000_000)
        row.amount = -10
        row.transactionDescription = name
        row.bankName = "Banco X"
        row.createdAt = Date(timeIntervalSince1970: createdAt)
        row.dedupeKey = "ext:\(name)"
        row.externalIdentifier = name
        try context.save()
    }

    private func reply(_ request: URLRequest) throws -> StubSite.Reply {
        struct Body: Decodable {
            struct Put: Decodable {
                var banks: [AccountBank]?
                var transactions: [AccountTransaction]?
            }
            var put: Put
        }
        switch request.url?.path {
        case "/v1/state":
            return .init(body: String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
        case "/v1/changes":
            if writeFails { throw URLError(.networkConnectionLost) }
            let put = try JSONDecoder().decode(Body.self, from: request.httpBody!).put
            var changes = AccountChanges()
            changes.put.banks = put.banks ?? []
            changes.put.transactions = put.transactions ?? []
            let skipped = refuses ? Array(changes.put.transactions.prefix(1).map(\.id)) : []
            state = state.applying(changes, skipping: Set(skipped))
            if losesReply {
                losesReply = false
                throw URLError(.networkConnectionLost)
            }
            return .init(body: "{\"skipped\":\(String(decoding: try JSONEncoder().encode(skipped), as: UTF8.self))}")
        default:
            return StubSite.healthy(request)
        }
    }

    private func signedIn(email: String = "a@example.com") async throws -> Account {
        let account = Account(api: AccountAPI(session: StubSite(reply)), keychain: Secrets(), cache: cache)
        try await account.signIn(site: "finup.example.com", email: email, password: "senha-sintetica")
        return account
    }

    private func model(_ account: Account,
                       planner: @escaping LocalUploadModel.Planner = LocalUploadModel.background) -> LocalUploadModel {
        LocalUploadModel(account: account, context: context, defaults: defaults, planner: planner)
    }

    private func unsent(_ account: Account) -> Int {
        FinanceStore(context: context, account: account, defaults: defaults).localOnlyCount
    }

    private func send(_ account: Account) async -> LocalUploadModel {
        let model = model(account)
        await model.load()
        await model.replan()
        await model.send()
        return model
    }

    func testNoticeCountsOnlyWhatWasNotSent() async throws {
        try add("a", createdAt: 100)
        try add("b", createdAt: 200)
        let account = try await signedIn()
        XCTAssertEqual(unsent(account), 2)

        writeFails = true
        let model = await send(account)
        XCTAssertNotNil(model.failure)
        XCTAssertNil(model.outcome)
        XCTAssertEqual(unsent(account), 2)

        // "Continuar envio", with one row refused: still partial.
        writeFails = false
        refuses = true
        await model.replan()
        await model.send()
        XCTAssertEqual(model.outcome?.refused, 1)
        XCTAssertEqual(unsent(account), 2)

        refuses = false
        let done = await send(account)
        XCTAssertEqual(done.outcome, .init(sent: 1, alreadyThere: 1, refused: 0, incomplete: 0))
        XCTAssertEqual(unsent(account), 0)

        try add("c", createdAt: 300)
        XCTAssertEqual(unsent(account), 1)

        // Signing out keeps the mark; another account has its own.
        try await account.signOut()
        let same = try await signedIn()
        XCTAssertEqual(unsent(same), 1)
        let other = try await signedIn(email: "b@example.com")
        XCTAssertEqual(unsent(other), 3)
    }

    func testEverythingAlreadyThereAlsoClearsTheNotice() async throws {
        try add("a", createdAt: 100)
        let account = try await signedIn()
        _ = await send(account)
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(unsent(account), 1)

        let model = model(account)
        await model.load()
        await model.replan()
        XCTAssertEqual(model.preview?.plan.transactions, [])
        XCTAssertEqual(unsent(account), 0)
    }

    func testBlockStoredWithALostAnswerIsCounted() async throws {
        for n in 0..<1_001 { try add("r\(n)", createdAt: 100) }
        let account = try await signedIn()
        losesReply = true
        let model = await send(account)
        XCTAssertNotNil(model.failure)
        XCTAssertEqual(model.sentBefore, 1_000)

        await model.replan()
        await model.send()
        XCTAssertEqual(model.outcome, .init(sent: 1_001, alreadyThere: 0, refused: 0, incomplete: 0))
        XCTAssertEqual(state.transactions.count, 1_001)
        XCTAssertEqual(unsent(account), 0)
    }

    func testLostAnswerOfTheLastBlockEndsTheUpload() async throws {
        try add("a", createdAt: 100)
        let account = try await signedIn()
        losesReply = true
        let model = await send(account)
        XCTAssertNil(model.failure)
        XCTAssertEqual(model.outcome, .init(sent: 1, alreadyThere: 0, refused: 0, incomplete: 0))
    }

    func testLatePlanIsDiscarded() async throws {
        try add("a", createdAt: 100)
        let gate = Gate()
        let model = model(try await signedIn()) { rows, mapping, state in
            await gate.wait()
            return await LocalUploadModel.background(rows, mapping, state)
        }
        await model.load()
        let origin = LocalUpload.Origin.account(bankName: "Banco X", label: nil, isCard: false)
        let chosen = AccountBank(id: "z", name: "Escolhido", type: .checking, color: "#0A84FF", initialCents: 0, main: false)

        let old = Task { await model.replan() }
        while await gate.count < 1 { await Task.yield() }
        model.mapping[origin] = .new(chosen)
        let new = Task { await model.replan() }
        while await gate.count < 2 { await Task.yield() }

        await gate.open(1)
        await new.value
        await gate.open(0)
        await old.value
        XCTAssertEqual(model.preview?.plan.banks.map(\.id), ["z"])
        XCTAssertFalse(model.isPlanning)
    }

    func testCreateChoiceForAnOriginThatMatchedABankByName() throws {
        let row = LocalUpload.Row(id: "1", date: .now, amount: -1, description: "x", bankName: "Banco X")
        var state = state
        state.banks = [AccountBank(id: "b", name: "Banco X", type: .checking, color: "#0A84FF", initialCents: 0, main: true)]
        let origin = try XCTUnwrap(LocalUpload.origins([row], state: state).first)
        XCTAssertEqual(origin.suggestion, .existing("b"))
        XCTAssertEqual(origin.newBank?.id, LocalUpload.bankID(row.origin))
        XCTAssertEqual(origin.newBank?.name, "Banco X 2")
    }
}
