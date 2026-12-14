import Foundation

protocol URLSessioning: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: URLSessioning {}

protocol VoiceAPIClientProtocol: Sendable {
    func interpret(audioData: Data, mimeType: String) async throws -> VoiceInterpretResult
}

extension VoiceAPIClientProtocol {
    func interpret(audioData: Data) async throws -> VoiceInterpretResult {
        try await interpret(audioData: audioData, mimeType: "audio/m4a")
    }
}

final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class HTTPVoiceAPIClient: VoiceAPIClientProtocol {
    private static let requestTimeoutSeconds: TimeInterval = 25.0
    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeoutSeconds
        configuration.timeoutIntervalForResource = requestTimeoutSeconds
        return URLSession(configuration: configuration, delegate: NoRedirectSessionDelegate(), delegateQueue: nil)
    }()

    private let credentialsStore: any VoiceCredentialsStoring
    private let session: any URLSessioning
    private let now: @Sendable () -> Date

    init(
        credentialsStore: any VoiceCredentialsStoring = KeychainVoiceCredentialsStore(),
        session: any URLSessioning = HTTPVoiceAPIClient.defaultSession,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.credentialsStore = credentialsStore
        self.session = session
        self.now = now
    }

    func interpret(audioData: Data, mimeType: String) async throws -> VoiceInterpretResult {
        guard !audioData.isEmpty else {
            throw VoiceAPIError.invalidAudio
        }
        guard audioData.count <= VoiceRecordingLimits.maxUploadBytes else {
            throw VoiceAPIError.audioTooLarge
        }
        guard !mimeType.contains(where: \.isNewline) else {
            throw VoiceAPIError.unsupportedMediaType
        }

        let credentials: VoiceAPICredentials
        do {
            guard let loaded = try credentialsStore.load() else {
                throw VoiceAPIError.missingConfiguration
            }
            credentials = loaded
        } catch let apiError as VoiceAPIError {
            throw apiError
        } catch {
            throw VoiceAPIError.missingConfiguration
        }

        let validatedBaseURL = try VoiceEndpointValidator.validate(baseURLString: credentials.baseURL.absoluteString)
        let trimmedToken = credentials.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty, !trimmedToken.contains(where: \.isNewline) else {
            throw VoiceAPIError.missingConfiguration
        }

        let endpointURL = validatedBaseURL
            .appendingPathComponent("v1")
            .appendingPathComponent("voice-entries")

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeoutSeconds
        request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
        let normalizedMime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue(normalizedMime.isEmpty ? "audio/m4a" : normalizedMime, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = audioData

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw VoiceAPIError.networkFailure
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw VoiceAPIError.networkFailure
        }

        switch httpResponse.statusCode {
        case 200:
            return try decodeSuccessResponse(from: data)
        case 400:
            throw VoiceAPIError.invalidAudio
        case 401:
            throw VoiceAPIError.unauthorized
        case 413:
            throw VoiceAPIError.audioTooLarge
        case 415:
            throw VoiceAPIError.unsupportedMediaType
        case 422:
            throw decodeUnprocessableEntity(from: data)
        case 500...599:
            throw VoiceAPIError.serverUnavailable
        default:
            throw VoiceAPIError.serverUnavailable
        }
    }

    private func decodeSuccessResponse(from data: Data) throws -> VoiceInterpretResult {
        let payload: SuccessResponsePayload
        do {
            payload = try JSONDecoder().decode(SuccessResponsePayload.self, from: data)
        } catch {
            throw VoiceAPIError.serverUnavailable
        }

        guard let kind = VoiceEntryKind(rawValue: payload.entry.kind),
              let amount = payload.entry.decimalAmount,
              !amount.isNaN,
              amount > 0,
              amount < Decimal(10_000_000) else {
            throw VoiceAPIError.serverUnavailable
        }

        let sanitizedDescription = Self.sanitizeDescription(payload.entry.description)
        let resolvedDate = Self.resolveEntryDate(rawDate: payload.entry.date, referenceNow: now())
        let draft = VoiceEntryDraft(
            kind: kind,
            amount: amount,
            description: sanitizedDescription,
            date: resolvedDate,
            transcript: payload.transcript
        )
        return VoiceInterpretResult(transcript: payload.transcript, draft: draft)
    }

    private func decodeUnprocessableEntity(from data: Data) -> VoiceAPIError {
        guard let payload = try? JSONDecoder().decode(ErrorResponsePayload.self, from: data) else {
            return .invalidAudio
        }
        switch payload.error {
        case "not_an_entry":
            return .notAnEntry(transcript: payload.transcript ?? "")
        case "audio_too_long":
            return .audioTooLong(
                seconds: payload.seconds,
                max: payload.max ?? Int(VoiceRecordingLimits.maxDurationSeconds)
            )
        default:
            return .invalidAudio
        }
    }

    private static func sanitizeDescription(_ raw: String) -> String {
        let withoutPipes = raw.replacingOccurrences(of: "|", with: " ")
        let trimmed = withoutPipes.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Lançamento por voz" : trimmed
        if base.count <= VoiceRecordingLimits.maxDescriptionLength {
            return base
        }
        return String(base.prefix(VoiceRecordingLimits.maxDescriptionLength))
    }

    private static func resolveEntryDate(rawDate: String?, referenceNow: Date) -> Date {
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = .current
        let localComponents = localCalendar.dateComponents([.year, .month, .day], from: referenceNow)
        let currentYear = localComponents.year ?? 2026
        let fallbackDate = SpendingSummary.calendar.date(
            from: DateComponents(
                year: localComponents.year,
                month: localComponents.month,
                day: localComponents.day
            )
        ) ?? SpendingSummary.calendar.startOfDay(for: referenceNow)

        guard let rawDate = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines),
              rawDate.count == 10 else {
            return fallbackDate
        }

        let parts = rawDate.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (2000...(currentYear + 1)).contains(year) else {
            return fallbackDate
        }

        let desired = DateComponents(year: year, month: month, day: day)
        guard let candidate = SpendingSummary.calendar.date(from: desired) else {
            return fallbackDate
        }
        let verified = SpendingSummary.calendar.dateComponents([.year, .month, .day], from: candidate)
        guard verified.year == year, verified.month == month, verified.day == day else {
            return fallbackDate
        }
        return candidate
    }
}

private struct SuccessResponsePayload: Decodable, Sendable {
    struct EntryPayload: Decodable, Sendable {
        let kind: String
        let decimalAmount: Decimal?
        let description: String
        let date: String?

        private enum CodingKeys: String, CodingKey {
            case kind
            case amount
            case description
            case date
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.kind = try container.decode(String.self, forKey: .kind)
            self.description = try container.decode(String.self, forKey: .description)
            self.date = try container.decodeIfPresent(String.self, forKey: .date)
            if let amountString = try? container.decode(String.self, forKey: .amount) {
                self.decimalAmount = Decimal(
                    string: amountString.trimmingCharacters(in: .whitespacesAndNewlines),
                    locale: Locale(identifier: "en_US_POSIX")
                )
            } else if let amountDecimal = try? container.decode(Decimal.self, forKey: .amount) {
                self.decimalAmount = amountDecimal
            } else {
                self.decimalAmount = nil
            }
        }
    }

    let transcript: String
    let entry: EntryPayload
}

private struct ErrorResponsePayload: Decodable, Sendable {
    let error: String?
    let transcript: String?
    let seconds: Double?
    let max: Int?
}
