import CoreData
import Foundation
import XCTest
@testable import finup

private final class MemorySecrets: SecretStoring, @unchecked Sendable {
    var data: Data?
    var locked = false

    func read() throws -> Data? {
        if locked { throw URLError(.noPermissionsToReadFile) }
        return data
    }
    func write(_ data: Data) throws { self.data = data }
    func delete() throws { data = nil }
}

@MainActor
final class AccountTests: XCTestCase {
    private let secrets = MemorySecrets()
    private let cache = AccountCache(url: URL.temporaryDirectory.appending(path: "account-\(UUID().uuidString)/estado.json"))

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: cache.url.deletingLastPathComponent())
    }

    private func account(_ stub: StubSite) -> Account {
        Account(api: AccountAPI(session: stub), keychain: secrets, cache: cache)
    }

    private func signedIn(_ stub: StubSite = StubSite()) async throws -> Account {
        let account = account(stub)
        try await account.signIn(site: "finup.example.com", email: "a@example.com", password: "senha-sintetica")
        return account
    }

    /// A store with one movement that only exists on the iPhone.
    private func localData() throws -> PersistenceController {
        let persistence = PersistenceController(inMemory: true)
        let row = ImportedTransaction(context: persistence.container.viewContext)
        row.id = UUID()
        row.importBatchID = UUID()
        row.date = day(2026, 11, 1)
        row.createdAt = Date()
        row.amount = -10
        row.bankName = "Local"
        row.transactionDescription = "Só no iPhone"
        row.dedupeKey = "teste"
        try persistence.container.viewContext.save()
        return persistence
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        SpendingSummary.calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testLastReadingSurvivesAndShowsWhenTheNetworkFails() async throws {
        _ = try await signedIn()
        XCTAssertFalse(String(decoding: try XCTUnwrap(secrets.data), as: UTF8.self).contains("senha-sintetica"))

        let reopened = account(StubSite { _ in throw URLError(.notConnectedToInternet) })
        await reopened.refresh()

        XCTAssertEqual(reopened.state?.transactions.map(\.name), ["Mercado"])
        XCTAssertNotNil(reopened.updatedAt)
        XCTAssertEqual(reopened.refreshError, .offline)
        XCTAssertFalse(reopened.isExpired)
    }

    func testExpiredSessionKeepsCacheAndCoreData() async throws {
        let stub = StubSite()
        let account = try await signedIn(stub)
        let persistence = try localData()
        let store = FinanceStore(context: persistence.container.viewContext, account: account)
        XCTAssertEqual(store.movements.map(\.title), ["Mercado"])
        XCTAssertEqual(store.localOnlyCount, 1)

        stub.handler = { _ in .init(status: 401) }
        await account.refresh()

        XCTAssertTrue(account.isExpired)
        XCTAssertNotNil(cache.load())
        XCTAssertEqual(try persistence.container.viewContext.count(for: NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")), 1)
        // The expiry is remembered by the next launch.
        XCTAssertTrue(self.account(StubSite()).isExpired)
    }

    func testSignOutRemovesSessionAndCacheButNotCoreData() async throws {
        let stub = StubSite()
        let account = try await signedIn(stub)
        let persistence = try localData()
        let store = FinanceStore(context: persistence.container.viewContext, account: account)

        stub.handler = { _ in throw URLError(.notConnectedToInternet) }
        try await account.signOut()

        XCTAssertFalse(account.isActive)
        XCTAssertNil(secrets.data)
        XCTAssertNil(cache.load())
        XCTAssertFalse(store.usesAccount)
        XCTAssertEqual(store.movements.map(\.title), ["Só no iPhone"])
        XCTAssertEqual(store.banks.map(\.name), ["Local"])
        XCTAssertTrue(store.balances.isEmpty)
    }

    func testSignOutWithExpiredSessionNeedsNoNetwork() async throws {
        let stub = StubSite()
        let account = try await signedIn(stub)
        let persistence = try localData()
        let store = FinanceStore(context: persistence.container.viewContext, account: account)
        stub.handler = { _ in .init(status: 401) }
        await account.refresh()
        XCTAssertTrue(account.isExpired)
        let calls = stub.requests.count

        try await account.signOut()

        XCTAssertEqual(stub.requests.count, calls)
        XCTAssertNil(secrets.data)
        XCTAssertNil(cache.load())
        XCTAssertFalse(account.isActive)
        XCTAssertEqual(store.movements.map(\.title), ["Só no iPhone"])
        XCTAssertEqual(try persistence.container.viewContext.count(for: NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")), 1)
    }

    func testUnreadableKeychainIsNotNoAccount() async throws {
        _ = try await signedIn()
        secrets.locked = true
        let account = account(StubSite())
        let store = FinanceStore(context: try localData().container.viewContext, account: account)

        XCTAssertTrue(account.isActive)
        XCTAssertFalse(account.isExpired)
        XCTAssertTrue(store.loadFailed)
        XCTAssertTrue(store.movements.isEmpty, "local data must not pose as the account")

        secrets.locked = false
        account.restore()
        XCTAssertEqual(store.movements.map(\.title), ["Mercado"])
        XCTAssertFalse(store.loadFailed)
    }

    /// Expected numbers come from the site's own code (web/src/lib/summary.ts:
    /// monthSummary, spentByCategory, spentOn; changes.ts: bankBalance), run
    /// with node over this same synthetic state.
    func testAccountTotalsMatchTheSite() throws {
        func bank(_ id: String, _ type: AccountBank.Kind, _ initial: Int) -> AccountBank {
            AccountBank(id: id, name: id, type: type, color: "#0A84FF", initialCents: initial, main: id == "cc")
        }
        func t(_ id: String, _ date: String, _ name: String, _ category: String, _ bank: String, _ cents: Int,
               transfer: Bool = false, source: AccountTransaction.Source = .imported) -> AccountTransaction {
            AccountTransaction(id: id, date: date, name: name, categoryId: category, bankId: bank, cents: cents,
                               source: source, isTransfer: transfer, transferSetByUser: false, dedupeKey: source == .manual ? nil : "k" + id)
        }
        let state = AccountState(
            banks: [bank("cc", .checking, 100_000), bank("card", .card, 0), bank("sav", .savings, 500_000)],
            categories: ["alim", "transp", "lazer", "salario", "outros"].map {
                AccountCategory(id: $0, name: $0, icon: "dots", color: "#AEAEB2", kind: .both)
            },
            transactions: [
                t("old", "2026-10-31", "Outubro", "alim", "cc", -999),
                t("sal", "2026-11-05", "Salário", "salario", "cc", 500_000),
                t("market", "2026-11-10", "Mercado", "alim", "cc", -25_000),
                t("ride", "2026-11-10", "Corrida", "transp", "card", -8_000),
                t("cardBack", "2026-11-12", "Loja X", "lazer", "card", 3_000),
                t("refund", "2026-11-13", "Estorno mercado", "alim", "cc", 2_000),
                t("out", "2026-11-15", "Pix para poupança", "outros", "cc", -100_000, transfer: true),
                t("in", "2026-11-15", "Pix recebido", "outros", "sav", 100_000, transfer: true),
                t("bill", "2026-11-20", "Pagamento de fatura", "outros", "cc", -8_000, transfer: true),
                t("paid", "2026-11-20", "Pagamento recebido", "outros", "card", 8_000, transfer: true),
                t("hand", "2026-11-10", "Padaria", "alim", "cc", -1_550, source: .manual),
            ],
            settings: AccountSettings(dailyLimitCents: 10_000, monthBudgetCents: 0))

        let movements = FinanceStore.movements(state)
        let month = day(2026, 11, 1)

        let summary = SpendingSummary.monthBalance(FinanceStore.points(movements), containing: month)
        XCTAssertEqual(summary.income, Decimal(500_000) / 100)
        XCTAssertEqual(summary.spent, Decimal(29_550) / 100)
        XCTAssertEqual(summary.leftover, Decimal(470_450) / 100)
        XCTAssertEqual(FinanceStore.spent(on: day(2026, 11, 10), in: movements), Decimal(34_550) / 100)

        let categories = FinanceStore.spentByCategory(movements, inMonthOf: month)
        XCTAssertEqual(categories.map(\.category.id), ["alim", "transp"])
        XCTAssertEqual(categories.map(\.spent), [Decimal(24_550) / 100, Decimal(8_000) / 100])
        XCTAssertEqual(FinanceStore.spentByCategory(movements, inMonthOf: month, bank: "card").map(\.category.id), ["transp"])

        XCTAssertEqual(FinanceStore.balances(state).map(\.balance),
                       [Decimal(466_451) / 100, Decimal(3_000) / 100, Decimal(600_000) / 100])
        // Newest first; on the same day, the last of the list first.
        XCTAssertEqual(movements.filter { $0.date == day(2026, 11, 10) }.map(\.title), ["Padaria", "Corrida", "Mercado"])
    }
}
