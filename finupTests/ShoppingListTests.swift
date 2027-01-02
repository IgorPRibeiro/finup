import Foundation
import XCTest
@testable import finup

private final class Secrets: SecretStoring, @unchecked Sendable {
    var data: Data?
    func read() throws -> Data? { data }
    func write(_ data: Data) throws { self.data = data }
    func delete() throws { data = nil }
}

@MainActor
final class ShoppingListTests: XCTestCase {
    private let cache = AccountCache(url: URL.temporaryDirectory.appending(path: "shopping-\(UUID().uuidString)/estado.json"))
    private let stub = StubSite()
    private var state = AccountState(banks: [], categories: [], transactions: [],
                                     settings: .init(dailyLimitCents: 0, monthBudgetCents: 0))

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: cache.url.deletingLastPathComponent())
    }

    private func item(_ id: String, _ name: String = "Arroz", done: Bool = false) -> AccountShoppingItem {
        AccountShoppingItem(id: id, name: name, quantity: "", done: done)
    }

    /// Signed in to a site that answers with `state`; `post` answers the writes.
    private func list(post: @escaping () -> StubSite.Reply = { .init(body: #"{"skipped":[]}"#) }) async throws -> ShoppingList {
        stub.handler = { [unowned self] request in
            switch request.url?.path {
            case "/v1/session": StubSite.healthy(request)
            case "/v1/changes": post()
            default: .init(body: String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
            }
        }
        let account = Account(api: AccountAPI(session: stub), keychain: Secrets(), cache: cache)
        try await account.signIn(site: "finup.example.com", email: "a@example.com", password: "senha-sintetica")
        stub.requests = []
        return ShoppingList(account: account)
    }

    private func object(_ data: Data?) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? NSDictionary)
    }

    private var posts: [Data?] { stub.requests.filter { $0.httpMethod == "POST" }.map(\.httpBody) }

    func testStateWithoutShoppingDecodesAsEmpty() throws {
        let old = Data(StubSite.stateJSON.utf8) // older API
        XCTAssertEqual(try JSONDecoder().decode(AccountState.self, from: old).shopping, [])

        let cached = #"{"state":\#(StubSite.stateJSON),"updatedAt":0}"#
        try FileManager.default.createDirectory(at: cache.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(cached.utf8).write(to: cache.url)
        XCTAssertEqual(cache.load()?.state.shopping, [])
    }

    func testShoppingBodyLeavesOutEmptyGroups() throws {
        var changes = AccountChanges()
        changes.put.shopping = [item("s1")]
        XCTAssertEqual(try object(changes.body()),
                       ["put": ["shopping": [["id": "s1", "name": "Arroz", "quantity": "", "done": false]]]])
        changes = AccountChanges()
        changes.delete.shopping = ["s1"]
        XCTAssertEqual(try object(changes.body()), ["delete": ["shopping": ["s1"]]])
    }

    func testMarkAndEditKeepWhatChangedOnTheSite() async throws {
        state.shopping = [item("s1")]
        let list = try await list()
        let seen = try XCTUnwrap(list.items.first)
        state.shopping[0].name = "Arroz integral"

        await list.toggle(seen)
        XCTAssertEqual(try object(posts.last ?? nil),
                       ["put": ["shopping": [["id": "s1", "name": "Arroz integral", "quantity": "", "done": true]]]])

        state.shopping[0].done = true
        await list.edit(seen, name: seen.name, quantity: "1 kg")
        XCTAssertEqual(try object(posts.last ?? nil),
                       ["put": ["shopping": [["id": "s1", "name": "Arroz integral", "quantity": "1 kg", "done": true]]]])
    }

    func testItemDeletedOnTheSiteIsNotRecreated() async throws {
        state.shopping = [item("s1")]
        let list = try await list()
        let seen = try XCTUnwrap(list.items.first)
        state.shopping = []

        await list.toggle(seen)

        XCTAssertTrue(posts.isEmpty)
        XCTAssertTrue(list.items.isEmpty)
    }

    func testClearDoneOnlyDeletesWhatWasSeenAndStillIsDone() async throws {
        state.shopping = [item("seen", done: true), item("unmarked", done: true), item("open")]
        let list = try await list()
        state.shopping = [item("seen", done: true), item("unmarked"), item("open"), item("new", done: true)]

        await list.clearDone()

        XCTAssertEqual(try object(posts.last ?? nil), ["delete": ["shopping": ["seen"]]])
    }

    func testFailureUndoesTheScreenAndKeepsEveryNewItemToSendAgain() async throws {
        state.shopping = [item("s1")]
        var status = 502
        let list = try await list { .init(status: status, body: #"{"skipped":[]}"#) }

        await list.toggle(state.shopping[0])
        XCTAssertEqual(list.items, state.shopping)
        XCTAssertEqual(list.error as? AccountError, .serverDown)
        XCTAssertTrue(list.unsent.isEmpty)

        for name in ["  Feijão ", "Café"] {
            list.name = name
            await list.add()
        }
        XCTAssertEqual(list.name, "")
        XCTAssertEqual(list.unsent.map(\.name), ["Feijão", "Café"])
        XCTAssertEqual(list.items, state.shopping)
        let ids = list.unsent.map(\.id)

        await list.retryUnsent()
        XCTAssertEqual(list.unsent.map(\.id), ids)

        status = 200
        stub.requests = []
        await list.retryUnsent()
        XCTAssertTrue(list.unsent.isEmpty)
        XCTAssertEqual(posts.count, 1)
        let sent = try object(posts[0])["put"] as? [String: [[String: Any]]]
        XCTAssertEqual(sent?["shopping"]?.compactMap { $0["id"] as? String }, ids)
    }

    func testUnsentItemsDoNotFollowIntoAnotherAccount() async throws {
        let list = try await list { .init(status: 502) }
        list.name = "Feijão"
        await list.add()

        try await list.account?.signOut()
        try await list.account?.signIn(site: "finup.example.com", email: "b@example.com", password: "senha-sintetica")
        stub.requests = []
        await list.retryUnsent()

        XCTAssertTrue(list.unsent.isEmpty)
        XCTAssertTrue(posts.isEmpty)
    }
}
