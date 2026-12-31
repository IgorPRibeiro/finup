import Foundation

struct VoiceAPICredentials: Equatable, Sendable {
    let baseURL: URL
    let token: String
}

protocol VoiceCredentialsStoring: Sendable {
    func load() throws -> VoiceAPICredentials?
    func save(baseURLString: String, token: String) throws
    func clear() throws
}

enum VoiceEndpointValidator {
    static func validate(baseURLString: String) throws -> URL {
        #if DEBUG
        return try validate(baseURLString: baseURLString, allowLoopbackHTTP: true)
        #else
        return try validate(baseURLString: baseURLString, allowLoopbackHTTP: false)
        #endif
    }

    static func validate(baseURLString: String, allowLoopbackHTTP: Bool) throws -> URL {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else {
            throw VoiceAPIError.insecureEndpoint
        }
        guard components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            throw VoiceAPIError.insecureEndpoint
        }

        let isSecureScheme: Bool
        switch scheme {
        case "https":
            isSecureScheme = true
        case "http":
            isSecureScheme = allowLoopbackHTTP && (host == "localhost" || host == "127.0.0.1")
        default:
            isSecureScheme = false
        }

        guard isSecureScheme else {
            throw VoiceAPIError.insecureEndpoint
        }

        if components.path == "/" {
            components.path = ""
        } else if components.path.hasSuffix("/") {
            components.path.removeLast()
        }

        guard let url = components.url else {
            throw VoiceAPIError.insecureEndpoint
        }
        return url
    }
}

final class KeychainVoiceCredentialsStore: VoiceCredentialsStoring, Sendable {
    private static let accountName = "voice_api_credentials"

    private struct StoredPayload: Codable, Sendable {
        let baseURL: String
        let token: String
    }

    private let item: KeychainItem
    private let fallbackBaseURLString: String?
    private let fallbackToken: String?

    init(
        service: String = "com.igorpr.finup.voice-api",
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary
    ) {
        self.item = KeychainItem(service: service, account: Self.accountName)
        self.fallbackBaseURLString = Self.resolveFallbackBaseURL(
            environment: environment,
            infoDictionary: infoDictionary
        )
        self.fallbackToken = Self.resolveFallbackToken(
            environment: environment,
            infoDictionary: infoDictionary
        )
    }

    func load() throws -> VoiceAPICredentials? {
        let data: Data?
        do { data = try item.read() } catch { throw VoiceAPIError.missingConfiguration }
        guard let data else { return try loadBootstrapFallback() }
        return try decodeCredentials(from: data)
    }

    func save(baseURLString: String, token: String) throws {
        let validatedURL = try VoiceEndpointValidator.validate(baseURLString: baseURLString)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty, !trimmedToken.contains(where: \.isNewline) else {
            throw VoiceAPIError.missingConfiguration
        }

        let payload = StoredPayload(baseURL: validatedURL.absoluteString, token: trimmedToken)
        let encoded = try JSONEncoder().encode(payload)

        do { try item.write(encoded) } catch { throw VoiceAPIError.missingConfiguration }
    }

    func clear() throws {
        do { try item.delete() } catch { throw VoiceAPIError.missingConfiguration }
    }

    func decodeCredentials(from data: Data) throws -> VoiceAPICredentials {
        let payload: StoredPayload
        do {
            payload = try JSONDecoder().decode(StoredPayload.self, from: data)
        } catch {
            throw VoiceAPIError.missingConfiguration
        }

        let trimmedToken = payload.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty, !trimmedToken.contains(where: \.isNewline) else {
            throw VoiceAPIError.missingConfiguration
        }
        let validatedURL = try VoiceEndpointValidator.validate(baseURLString: payload.baseURL)
        return VoiceAPICredentials(baseURL: validatedURL, token: trimmedToken)
    }

    private func loadBootstrapFallback() throws -> VoiceAPICredentials? {
        guard let fallbackBaseURLString,
              let fallbackToken,
              !fallbackBaseURLString.isEmpty,
              !fallbackToken.isEmpty,
              !fallbackToken.contains(where: \.isNewline) else {
            return nil
        }
        let validatedURL = try VoiceEndpointValidator.validate(baseURLString: fallbackBaseURLString)
        return VoiceAPICredentials(baseURL: validatedURL, token: fallbackToken)
    }

    private static func resolveFallbackBaseURL(
        environment: [String: String],
        infoDictionary: [String: Any]?
    ) -> String? {
        if let envURL = cleanSetting(environment["FINUP_API_BASE_URL"]) {
            return envURL
        }
        return cleanSetting(infoDictionary?["FINUP_API_BASE_URL"] as? String)
    }

    private static func resolveFallbackToken(
        environment: [String: String],
        infoDictionary: [String: Any]?
    ) -> String? {
        #if DEBUG
        if let envToken = cleanSetting(environment["FINUP_API_TOKEN"]) {
            return envToken
        }
        if let debugEnvToken = cleanSetting(environment["FINUP_DEBUG_API_TOKEN"]) {
            return debugEnvToken
        }
        return cleanSetting(infoDictionary?["FINUP_DEBUG_API_TOKEN"] as? String)
        #else
        return nil
        #endif
    }

    private static func cleanSetting(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.hasPrefix("$(") else {
            return nil
        }
        return trimmed
    }
}
