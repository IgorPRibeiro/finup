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
final class AccountWriteTests: XCTestCase {
    private let secrets = Secrets()
    private let cache = AccountCache(url: URL.temporaryDirectory.appending(path: "account-\(UUID().uuidString)/estado.json"))

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: cache.url.deletingLastPathComponent())
    }

    private func signedIn(_ stub: StubSite) async throws -> Account {
        let account = Account(api: AccountAPI(session: stub), keychain: secrets, cache: cache)
        try await account.signIn(site: "finup.example.com", email: "a@example.com", password: "senha-sintetica")
        stub.requests = []
        return account
    }

    private func entry(_ id: String) -> AccountTransaction {
        AccountTransaction(id: id, date: "2026-11-11", name: "Padaria", categoryId: "outros", bankId: "b1", cents: -900,
                           source: .manual, isTransfer: false, transferSetByUser: false, dedupeKey: nil)
    }

    private func adding(_ ids: String...) -> AccountChanges {
        var changes = AccountChanges()
        changes.put.transactions = ids.map(entry)
        return changes
    }

    /// The server answers `POST /v1/changes` with `reply`.
    private func site(_ reply: @escaping () throws -> StubSite.Reply) -> (URLRequest) throws -> StubSite.Reply {
        { $0.url?.path == "/v1/changes" ? try reply() : StubSite.healthy($0) }
    }

    private func object(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    func testOnlyFilledGroupsAreEncoded() throws {
        XCTAssertTrue(AccountChanges().isEmpty)
        XCTAssertEqual(try object(AccountChanges().body()), [:])

        var changes = AccountChanges()
        changes.delete.banks = ["b9"]
        XCTAssertFalse(changes.isEmpty)
        XCTAssertEqual(try object(changes.body()), ["delete": ["banks": ["b9"]]])

        changes = AccountChanges(settings: .init(dailyLimitCents: 100, monthBudgetCents: 0))
        XCTAssertEqual(try object(changes.body()), ["settings": ["dailyLimitCents": 100, "monthBudgetCents": 0]])

        let body = try object(adding("n1").body())
        XCTAssertEqual(body.allKeys as? [String], ["put"])
        let put = try XCTUnwrap(body["put"] as? [String: [[String: Any]]])
        XCTAssertEqual(Array(put.keys), ["transactions"])
        XCTAssertEqual(put["transactions"]?.first?.count, 10)
        XCTAssertTrue(put["transactions"]?.first?["dedupeKey"] is NSNull)
    }

    func testCommitReadsThenWritesAndKeepsOnlyWhatWasAccepted() async throws {
        let stub = StubSite()
        let account = try await signedIn(stub)
        stub.handler = site { .init(body: #"{"skipped":["n2"]}"#) }

        let skipped = try await account.commit { state in
            XCTAssertEqual(state.transactions.map(\.id), ["t1"])
            return self.adding("n1", "n2")
        }

        XCTAssertEqual(skipped, ["n2"])
        XCTAssertEqual(stub.requests.map { "\($0.httpMethod!) \($0.url!.path)" }, ["GET /v1/state", "POST /v1/changes"])
        XCTAssertEqual(stub.requests[1].value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(stub.requests[1].value(forHTTPHeaderField: "Cookie"), "__Host-finup=abc123")
        XCTAssertEqual(account.state?.transactions.map(\.id), ["t1", "n1"])
        XCTAssertEqual(cache.load()?.state.transactions.map(\.id), ["t1", "n1"])
    }

    func testEmptyChangeIsNotSent() async throws {
        let stub = StubSite()
        let account = try await signedIn(stub)

        let skipped = try await account.commit { _ in AccountChanges() }

        XCTAssertTrue(skipped.isEmpty)
        XCTAssertEqual(stub.requests.map(\.httpMethod), ["GET"])
    }

    func testFailedWriteKeepsTheLatestReadingWithoutTheChange() async throws {
        let stub = StubSite()
        let account = try await signedIn(stub)
        let replies: [(StubSite.Reply, AccountError)] = [
            (.init(status: 502), .serverDown), (.init(status: 400), .rejected), (.init(status: 413), .tooLarge),
            (.init(body: "<!doctype html>"), .serverDown),
        ]
        for (reply, expected) in replies {
            stub.handler = { request in
                request.url?.path == "/v1/changes" ? reply
                    : .init(body: StubSite.stateJSON.replacingOccurrences(of: "Mercado", with: "Mudou no site"))
            }
            do {
                _ = try await account.commit { _ in self.adding("n1") }
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? AccountError, expected)
            }
            XCTAssertEqual(account.state?.transactions.map(\.name), ["Mudou no site"])
            XCTAssertEqual(cache.load()?.state.transactions.map(\.id), ["t1"])
            XCTAssertFalse(account.isExpired)
        }
    }

    func testUnauthorizedExpiresTheSessionOnReadOrWrite() async throws {
        for failing in ["/v1/state", "/v1/changes"] {
            let stub = StubSite()
            let account = try await signedIn(stub)
            stub.handler = { $0.url?.path == failing ? .init(status: 401) : StubSite.healthy($0) }

            for _ in 0..<2 { // the second call already finds the session expired
                do {
                    _ = try await account.commit { _ in self.adding("n1") }
                    XCTFail("expected expired")
                } catch {
                    XCTAssertEqual(error as? AccountError, .expired)
                }
            }
            XCTAssertTrue(account.isExpired, failing)
            XCTAssertEqual(account.state?.transactions.map(\.id), ["t1"])
            XCTAssertEqual(stub.requests.count, failing == "/v1/state" ? 1 : 2)
        }
    }

    func testWithoutAccountNothingIsSent() async throws {
        let stub = StubSite()
        let account = Account(api: AccountAPI(session: stub), keychain: secrets, cache: cache)
        do {
            _ = try await account.commit { _ in self.adding("n1") }
            XCTFail("expected expired")
        } catch {
            XCTAssertEqual(error as? AccountError, .expired)
        }
        XCTAssertTrue(stub.requests.isEmpty)
    }
}
