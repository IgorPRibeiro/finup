import Foundation
import XCTest
@testable import finup

/// Answers the account API without a network.
final class StubSite: URLSessioning, @unchecked Sendable {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = ""
    }

    var requests: [URLRequest] = []
    var handler: (URLRequest) throws -> Reply

    init(_ handler: @escaping (URLRequest) throws -> Reply = StubSite.healthy) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        let reply = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        return (Data(reply.body.utf8), response)
    }

    static func healthy(_ request: URLRequest) -> Reply {
        switch (request.httpMethod, request.url?.path) {
        case ("POST", "/v1/session"):
            Reply(status: 204, headers: ["Set-Cookie": "__Host-finup=abc123; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=2592000"])
        case ("DELETE", "/v1/session"): Reply(status: 204)
        default: Reply(body: stateJSON)
        }
    }

    static let stateJSON = """
    {"banks":[{"id":"b1","name":"Banco Teste","type":"Conta corrente","color":"#0A84FF","initialCents":1000,"main":true}],
     "categories":[{"id":"outros","name":"Outros","icon":"dots","color":"#AEAEB2","kind":"ambos"}],
     "transactions":[{"id":"t1","date":"2026-11-10","name":"Mercado","categoryId":"outros","bankId":"b1","cents":-2500,
       "source":"Manual","isTransfer":false,"transferSetByUser":false,"dedupeKey":null}],
     "settings":{"dailyLimitCents":10000,"monthBudgetCents":0}}
    """
}

final class AccountAPITests: XCTestCase {
    private let site = URL(string: "https://finup.example.com")!

    func testCookieIsExtractedAndSentBack() async throws {
        let stub = StubSite()
        let api = AccountAPI(session: stub)

        let cookie = try await api.signIn(site: site, email: "a@example.com", password: "senha-sintetica")
        XCTAssertEqual(cookie, "__Host-finup=abc123")
        _ = try await api.load(site: site, cookie: cookie)
        try await api.signOut(site: site, cookie: cookie)

        XCTAssertEqual(stub.requests.map { $0.url?.absoluteString }, [
            "https://finup.example.com/v1/session", "https://finup.example.com/v1/state", "https://finup.example.com/v1/session",
        ])
        XCTAssertNil(stub.requests[0].value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(stub.requests[1].value(forHTTPHeaderField: "Cookie"), cookie)
        XCTAssertEqual(stub.requests[2].httpMethod, "DELETE")
        XCTAssertEqual(stub.requests[2].value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertNil(stub.requests[0].value(forHTTPHeaderField: "Sec-Fetch-Site"))
    }

    func testEachFailureHasItsOwnError() async {
        func signInError(_ handler: @escaping (URLRequest) throws -> StubSite.Reply) async -> AccountError? {
            do {
                _ = try await AccountAPI(session: StubSite(handler)).signIn(site: site, email: "a@example.com", password: "x")
                return nil
            } catch { return error as? AccountError }
        }
        func loadError(_ handler: @escaping (URLRequest) throws -> StubSite.Reply) async -> AccountError? {
            do {
                _ = try await AccountAPI(session: StubSite(handler)).load(site: site, cookie: "finup=x")
                return nil
            } catch { return error as? AccountError }
        }

        var error = await signInError { _ in .init(status: 401) }
        XCTAssertEqual(error, .wrongCredentials)
        error = await signInError { _ in .init(status: 429) }
        XCTAssertEqual(error, .tooManyAttempts)
        error = await signInError { _ in .init(status: 200, body: "<!doctype html>") }
        XCTAssertEqual(error, .wrongAddress)
        error = await loadError { _ in .init(status: 401) }
        XCTAssertEqual(error, .expired)
        error = await loadError { _ in .init(status: 502) }
        XCTAssertEqual(error, .serverDown)
        error = await loadError { _ in .init(status: 403) }
        XCTAssertEqual(error, .wrongAddress)
        error = await loadError { _ in .init(status: 308) }
        XCTAssertEqual(error, .wrongAddress)
        error = await loadError { _ in .init(body: "<!doctype html>") }
        XCTAssertEqual(error, .wrongAddress)
        error = await loadError { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(error, .offline)
        error = await loadError { _ in throw URLError(.timedOut) }
        XCTAssertEqual(error, .serverDown)
        error = await loadError { _ in throw URLError(.cannotConnectToHost) }
        XCTAssertEqual(error, .serverDown)
    }

    func testAddressWithoutSchemeGetsHTTPS() throws {
        XCTAssertEqual(try AccountAPI.siteURL(" finup.example.com/ ").absoluteString, "https://finup.example.com")
        for bad in ["", "http://finup.example.com", "ftp://finup.example.com"] {
            XCTAssertThrowsError(try AccountAPI.siteURL(bad)) { XCTAssertEqual($0 as? AccountError, .wrongAddress) }
        }
    }

    func testContractKeepsNullDedupeKey() throws {
        let state = try JSONDecoder().decode(AccountState.self, from: Data(StubSite.stateJSON.utf8))
        XCTAssertNil(state.transactions[0].dedupeKey)
        XCTAssertEqual(state.transactions[0].source, .manual)
        XCTAssertEqual(state.banks[0].type, .checking)
        XCTAssertEqual(state.settings.dailyLimitCents, 10000)

        // The API refuses a transaction without the key: it must go as null.
        let encoded = try JSONEncoder().encode(state.transactions[0])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertTrue(object["dedupeKey"] is NSNull)
        XCTAssertEqual(object.count, 10)
    }
}
