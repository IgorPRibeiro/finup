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

/// A site that keeps what is posted, and can fail or expire on demand.
private final class Server: @unchecked Sendable {
    var state = AccountState(
        banks: [AccountBank(id: "b1", name: "Banco Teste", type: .checking, color: "#0A84FF", initialCents: 0, main: true)],
        categories: [("outros", AccountCategory.Kind.both), ("alim", .spending), ("salario", .income)].map {
            AccountCategory(id: $0.0, name: $0.0, icon: "dots", color: "#AEAEB2", kind: $0.1)
        },
        transactions: [], settings: AccountSettings(dailyLimitCents: 0, monthBudgetCents: 0))
    var expired = false
    var postFails = false
    /// Transactions of each POST, including the failed ones.
    var posts: [[AccountTransaction]] = []

    private struct Body: Decodable {
        struct Put: Decodable { var transactions: [AccountTransaction]? }
        var put: Put?
        var settings: AccountSettings?
    }

    lazy var stub = StubSite { [unowned self] request in
        if request.url?.path == "/v1/session" { return StubSite.healthy(request) }
        if expired { return .init(status: 401) }
        if request.httpMethod == "POST" {
            let body = try JSONDecoder().decode(Body.self, from: request.httpBody ?? Data())
            let sent = body.put?.transactions ?? []
            posts.append(sent)
            if postFails { return .init(status: 502) }
            var changes = AccountChanges()
            changes.put.transactions = sent
            changes.settings = body.settings
            state = state.applying(changes)
            return .init(body: #"{"skipped":[]}"#)
        }
        return .init(body: String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
    }
}

/// With an account the screens write only to it; without one, only to Core Data.
@MainActor
final class AccountScreensTests: XCTestCase {
    private let server = Server()
    private let persistence = PersistenceController(inMemory: true)
    private let cache = AccountCache(url: URL.temporaryDirectory.appending(path: "screens-\(UUID().uuidString)/estado.json"))
    private let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).csv")

    override func setUp() async throws {
        try Data("Data;Descrição;Valor\n05/11/2026;Mercado Demo;-10,00\n06/12/2026;Salário;50,00".utf8).write(to: file)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: cache.url.deletingLastPathComponent())
        try? FileManager.default.removeItem(at: file)
    }

    private func account(signedIn: Bool = true) async throws -> Account {
        let account = Account(api: AccountAPI(session: server.stub), keychain: Secrets(), cache: cache)
        if signedIn { try await account.signIn(site: "finup.example.com", email: "a@example.com", password: "senha-sintetica") }
        return account
    }

    private func localCount() throws -> Int {
        try persistence.container.viewContext.count(for: NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction"))
    }

    private func settle(_ flow: StatementImportFlow) async throws {
        for _ in 0..<500 where flow.isWorking { try await Task.sleep(for: .milliseconds(10)) }
    }

    /// Opens the file and continues with the preselected bank.
    private func review(_ account: Account) async throws -> (StatementImportFlow, StatementImportFlow.AccountReview) {
        let flow = StatementImportFlow(importer: TransactionImporter(container: persistence.container),
                                       fileURL: file, account: account)
        try await settle(flow)
        XCTAssertEqual(flow.bankID, "b1")
        flow.review()
        return (flow, try XCTUnwrap(accountReview(flow)))
    }

    private func accountReview(_ flow: StatementImportFlow) -> StatementImportFlow.AccountReview? {
        if case .accountReview(let review) = flow.phase { return review }
        return nil
    }

    private func save(_ flow: StatementImportFlow, _ review: StatementImportFlow.AccountReview) async throws {
        flow.save(review)
        try await settle(flow)
    }

    private func savedCount(_ flow: StatementImportFlow) -> Int? {
        if case .done(let count) = flow.phase { return count }
        return nil
    }

    func testImportWritesOnceToTheAccountOnly() async throws {
        let account = try await account()
        let (flow, first) = try await review(account)
        XCTAssertEqual(first.rows.map(\.categoryId), ["alim", "salario"])
        try await save(flow, first)
        XCTAssertEqual(savedCount(flow), 2)
        XCTAssertEqual(server.posts.count, 1)
        XCTAssertEqual(try localCount(), 0)

        let (again, second) = try await review(account)
        XCTAssertTrue(second.rows.isEmpty)
        XCTAssertEqual(second.duplicates, 2)
        // The review made before the save finds everything there.
        try await save(again, first)
        XCTAssertEqual(savedCount(again), 0)
        XCTAssertEqual(server.posts.count, 1)
    }

    func testFailedSendReturnsToTheReviewAndRetriesTheSameIds() async throws {
        let (flow, first) = try await review(try await account())
        server.postFails = true
        try await save(flow, first)
        let failed = try XCTUnwrap(accountReview(flow))
        XCTAssertEqual(failed.error as? AccountError, .serverDown)

        server.postFails = false
        try await save(flow, failed)
        XCTAssertEqual(savedCount(flow), 2)
        XCTAssertEqual(server.posts.map { $0.map(\.id) }, Array(repeating: first.rows.map(\.id), count: 2))
    }

    func testExpiredSessionWhileSavingNeverFallsBackToTheIPhone() async throws {
        let account = try await account()
        let (flow, first) = try await review(account)
        server.expired = true
        try await save(flow, first)

        XCTAssertTrue(account.isExpired)
        XCTAssertEqual(accountReview(flow)?.error as? AccountError, .expired)
        XCTAssertTrue(server.posts.isEmpty)
        XCTAssertEqual(try localCount(), 0)
    }

    private func voiceFlow(_ account: Account, store: (any VoiceEntrySaving)? = nil) -> VoiceEntryFlow {
        let flow = VoiceEntryFlow(entryStore: store, notificationCenter: NotificationCenter(), account: account)
        flow.startManualEntry(fromTranscript: "almoço no restaurante")
        flow.updateAmountText("45,90")
        return flow
    }

    func testVoiceSavesBankCategorySignAndIdAndKeepsTheDraftOnFailure() async throws {
        let flow = voiceFlow(try await account())
        let id = try XCTUnwrap(flow.reviewDraft?.id).uuidString.lowercased()
        XCTAssertEqual(flow.selectedCategoryID, "alim")
        flow.updateDraftKind(.income)
        XCTAssertEqual(flow.selectedCategoryID, "outros", "the suggestion no longer fits")
        flow.updateDraftKind(.expense)
        flow.updateDraftCategory("outros")
        flow.updateDraftKind(.income)
        XCTAssertEqual(flow.selectedCategoryID, "outros", "a hand choice that fits stays")
        flow.updateDraftKind(.expense)

        server.postFails = true
        var saved = await flow.saveDraft()
        XCTAssertFalse(saved)
        XCTAssertEqual(flow.saveErrorMessage, AccountError.serverDown.message)
        XCTAssertEqual(flow.reviewDraft?.amount, Decimal(string: "45.90"))

        server.postFails = false
        saved = await flow.saveDraft()
        XCTAssertTrue(saved)
        let item = try XCTUnwrap(server.state.transactions.first)
        XCTAssertEqual(server.state.transactions.count, 1)
        XCTAssertEqual([item.id, item.bankId, item.categoryId], [id, "b1", "outros"])
        XCTAssertEqual(item.cents, -4590)
        XCTAssertEqual(item.source, .manual)
        XCTAssertNil(item.dedupeKey)
        XCTAssertEqual(try localCount(), 0)
    }

    func testTransferMarkKeepsWhatChangedOnTheSite() async throws {
        server.state.transactions = [AccountTransaction(
            id: "t1", date: "2026-11-10", name: "Pix", categoryId: "outros", bankId: "b1", cents: -100,
            source: .imported, isTransfer: false, transferSetByUser: false, dedupeKey: "k1")]
        let account = try await account()
        let store = FinanceStore(context: persistence.container.viewContext, account: account)
        server.state.transactions[0].categoryId = "alim" // changed on the site after the last reading

        await store.setTransfer(onAccount: "t1", true)
        await store.setTransfer(onAccount: "gone", true)

        XCTAssertNil(store.writeError)
        XCTAssertEqual(server.posts.count, 1)
        let item = try XCTUnwrap(server.state.transactions.first)
        XCTAssertEqual(server.state.transactions.count, 1)
        XCTAssertEqual(item.categoryId, "alim")
        XCTAssertTrue(item.isTransfer && item.transferSetByUser)
    }

    private func manualForm(_ account: Account, kind: ManualEntryForm.Kind = .expense) -> ManualEntryForm {
        let form = ManualEntryForm(account: account, kind: kind)
        form.cents = 4590
        return form
    }

    func testManualEntrySavesAmountSignDateBankAndCategory() async throws {
        server.state.banks.append(AccountBank(id: "b2", name: "Outro", type: .digital, color: "#0A84FF", initialCents: 0, main: false))
        let form = manualForm(try await account())
        XCTAssertEqual([form.selectedBankID, form.selectedCategoryID], ["b1", "outros"])
        form.bankID = "b2"
        form.categoryID = "alim"
        form.note = "  Feira  "
        form.date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 23)))

        let saved = await form.save()

        XCTAssertTrue(saved)
        let item = try XCTUnwrap(server.state.transactions.first)
        XCTAssertEqual([item.date, item.name, item.bankId, item.categoryId], ["2026-11-03", "Feira", "b2", "alim"])
        XCTAssertEqual(item.cents, -4590)
        XCTAssertEqual(item.source, .manual)
        XCTAssertNil(item.dedupeKey)
        XCTAssertFalse(item.isTransfer || item.transferSetByUser)
        XCTAssertEqual(try localCount(), 0)
    }

    func testManualEntryRetryKeepsTheIdAndSavesOnce() async throws {
        let form = manualForm(try await account())
        server.postFails = true
        var saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(form.error as? AccountError, .serverDown)

        server.postFails = false
        saved = await form.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(server.posts.count, 2)
        XCTAssertEqual(server.posts[0].map(\.id), server.posts[1].map(\.id))
        XCTAssertEqual(server.state.transactions.count, 1)
    }

    func testTwoEqualManualFormsCreateTwoEntries() async throws {
        let account = try await account()
        for _ in 0..<2 {
            let saved = await manualForm(account, kind: .income).save()
            XCTAssertTrue(saved)
        }
        XCTAssertEqual(server.state.transactions.map(\.cents), [4590, 4590])
    }

    func testManualEntryWithoutDescriptionUsesTheCategoryName() async throws {
        let form = manualForm(try await account())
        form.categoryID = "alim"
        form.note = "   "
        let saved = await form.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(server.state.transactions.map(\.name), ["alim"])
    }

    func testChangingTheKindReplacesOnlyACategoryThatDoesNotFit() async throws {
        let form = manualForm(try await account())
        form.categoryID = "alim"
        form.setKind(.income)
        XCTAssertEqual(form.selectedCategoryID, "outros", "back to the first")
        form.setKind(.expense)
        XCTAssertEqual(form.selectedCategoryID, "outros", "still fits")
    }

    func testManualEntryDoesNotSaveToABankOrCategoryThatIsGone() async throws {
        let form = manualForm(try await account())
        form.categoryID = "alim"
        server.state.categories.removeAll { $0.id == "alim" } // deleted on the site
        var saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(form.error as? AccountWriteProblem, .categoryGone)

        server.state.banks = []
        saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(form.error as? AccountWriteProblem, .bankGone)
        XCTAssertTrue(server.posts.isEmpty)
    }

    func testDailyLimitKeepsTheBudgetChangedOnTheSiteAndItsCents() async throws {
        let account = try await account()
        server.state.settings.monthBudgetCents = 250_000 // changed after the last reading

        try await account.saveDailyLimit(4_550)

        XCTAssertEqual(server.state.settings, AccountSettings(dailyLimitCents: 4_550, monthBudgetCents: 250_000))
        XCTAssertEqual(account.state?.settings.dailyLimitCents, 4_550)
        XCTAssertEqual(DailyLimitView.limitText(4_550), "45,50")
        XCTAssertEqual(DailyLimitView.limitText(10_000), "100")
    }

    func testWithoutAnAccountImportAndVoiceStayOnTheIPhone() async throws {
        let account = try await account(signedIn: false)
        let importer = TransactionImporter(container: persistence.container)
        let flow = StatementImportFlow(importer: importer, fileURL: file, account: account)
        XCTAssertNil(flow.account)
        try await settle(flow)
        flow.bankName = "Banco Teste"
        flow.accountLabel = "1"
        flow.review()
        try await settle(flow)
        guard case .review(let preview) = flow.phase else { return XCTFail("\(flow.phase)") }
        flow.save(preview)
        try await settle(flow)

        let voice = voiceFlow(account, store: CoreDataVoiceEntryStore(container: persistence.container))
        XCTAssertNil(voice.account)
        let saved = await voice.saveDraft()

        XCTAssertTrue(saved)
        XCTAssertEqual(try localCount(), 2) // one month of the file, plus the voice entry
        XCTAssertTrue(server.stub.requests.isEmpty)
    }
}
