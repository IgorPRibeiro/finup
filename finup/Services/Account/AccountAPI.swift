//
//  AccountAPI.swift
//  finup
//
//  Talks to the SITE address, like the browser does: the data routes only
//  accept calls that go through it. The session cookie is handled by hand so it
//  only ever lives in the Keychain.
//

import Foundation

struct AccountAPI: Sendable {
    var session: any URLSessioning = AccountAPI.defaultSession

    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration, delegate: NoRedirectSessionDelegate(), delegateQueue: nil)
    }()

    /// Typed address → site URL; without a scheme it is https.
    static func siteURL(_ text: String) throws -> URL {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try VoiceEndpointValidator.validate(baseURLString: text.contains("://") || text.isEmpty ? text : "https://" + text)
        } catch {
            throw AccountError.wrongAddress
        }
    }

    /// Returns the session cookie as a `name=value` pair.
    func signIn(site: URL, email: String, password: String) async throws -> String {
        let body = try JSONEncoder().encode(["email": email, "password": password])
        let (_, response) = try await send("POST", "session", site: site, body: body, unauthorized: .wrongCredentials)
        // The name is `__Host-finup` in production and `finup` in development.
        let headers = response.allHeaderFields as? [String: String] ?? [:]
        guard response.statusCode == 204,
              let cookie = HTTPCookie.cookies(withResponseHeaderFields: headers, for: site)
                  .first(where: { $0.name.hasSuffix("finup") && !$0.value.isEmpty })
        else { throw AccountError.wrongAddress }
        return "\(cookie.name)=\(cookie.value)"
    }

    func load(site: URL, cookie: String) async throws -> AccountState {
        let (data, _) = try await send("GET", "state", site: site, cookie: cookie)
        guard let state = try? JSONDecoder().decode(AccountState.self, from: data) else { throw AccountError.wrongAddress }
        return state
    }

    /// Returns the ids the server skipped (their `dedupeKey` already exists).
    func change(site: URL, cookie: String, changes: AccountChanges) async throws -> Set<String> {
        let (data, _) = try await send("POST", "changes", site: site, cookie: cookie, body: changes.body())
        guard let reply = try? JSONDecoder().decode([String: [String]].self, from: data), let skipped = reply["skipped"]
        else { throw AccountError.serverDown }
        return Set(skipped)
    }

    func signOut(site: URL, cookie: String) async throws {
        _ = try await send("DELETE", "session", site: site, cookie: cookie)
    }

    private func send(_ method: String, _ path: String, site: URL, cookie: String? = nil, body: Data? = nil,
                      unauthorized: AccountError = .expired) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: site.appendingPathComponent("v1").appendingPathComponent(path))
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.httpBody = body
        // Every write needs it, even without a body (the API's cross-site guard).
        if method != "GET" { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .networkConnectionLost:
                throw AccountError.offline
            default: throw AccountError.serverDown
            }
        } catch {
            throw AccountError.serverDown
        }

        guard let http = response as? HTTPURLResponse else { throw AccountError.serverDown }
        switch http.statusCode {
        case 200..<300: return (data, http)
        case 300..<400, 403, 404, 405: throw AccountError.wrongAddress
        case 400: throw AccountError.rejected
        case 401: throw unauthorized
        case 413: throw AccountError.tooLarge
        case 429: throw AccountError.tooManyAttempts
        default: throw AccountError.serverDown
        }
    }
}
