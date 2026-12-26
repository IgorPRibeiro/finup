import AVFoundation
import CoreData
import Foundation
import XCTest
@testable import finup

final class VoiceEntryServiceTests: XCTestCase {
    func testEndpointValidatorAcceptsHTTPSAndRejectsInsecureURLs() throws {
        let valid = try VoiceEndpointValidator.validate(baseURLString: "https://finup.example.com")
        XCTAssertEqual(valid.absoluteString, "https://finup.example.com")

        XCTAssertThrowsError(try VoiceEndpointValidator.validate(baseURLString: "http://finup.example.com")) { error in
            XCTAssertEqual(error as? VoiceAPIError, .insecureEndpoint)
        }
        XCTAssertThrowsError(try VoiceEndpointValidator.validate(baseURLString: "https://user:secret@finup.example.com")) { error in
            XCTAssertEqual(error as? VoiceAPIError, .insecureEndpoint)
        }
        XCTAssertThrowsError(try VoiceEndpointValidator.validate(baseURLString: "ftp://finup.example.com")) { error in
            XCTAssertEqual(error as? VoiceAPIError, .insecureEndpoint)
        }
        XCTAssertThrowsError(try VoiceEndpointValidator.validate(baseURLString: "   ")) { error in
            XCTAssertEqual(error as? VoiceAPIError, .insecureEndpoint)
        }
        XCTAssertThrowsError(try VoiceEndpointValidator.validate(baseURLString: "http://192.168.0.10:3000")) { error in
            XCTAssertEqual(error as? VoiceAPIError, .insecureEndpoint)
        }

        let debugLoopback = try VoiceEndpointValidator.validate(
            baseURLString: "http://127.0.0.1:3000",
            allowLoopbackHTTP: true
        )
        XCTAssertEqual(debugLoopback.absoluteString, "http://127.0.0.1:3000")

        let debugLocalhost = try VoiceEndpointValidator.validate(
            baseURLString: "http://localhost:3000",
            allowLoopbackHTTP: true
        )
        XCTAssertEqual(debugLocalhost.absoluteString, "http://localhost:3000")

        XCTAssertThrowsError(
            try VoiceEndpointValidator.validate(baseURLString: "http://localhost:3000", allowLoopbackHTTP: false)
        ) { error in
            XCTAssertEqual(error as? VoiceAPIError, .insecureEndpoint)
        }
    }

    func testKeychainCredentialsStoreRoundtripClearAndBootstrapFallback() throws {
        let service = "com.igorpr.finup.tests.\(UUID().uuidString)"
        let store = KeychainVoiceCredentialsStore(service: service, environment: [:], infoDictionary: [:])
        defer { try? store.clear() }

        XCTAssertNil(try store.load())

        try store.save(baseURLString: "https://finup.example.com", token: "tok_live_12345")
        let loaded = try store.load()
        XCTAssertEqual(loaded?.baseURL.absoluteString, "https://finup.example.com")
        XCTAssertEqual(loaded?.token, "tok_live_12345")

        XCTAssertNil(UserDefaults.standard.string(forKey: "FINUP_API_TOKEN"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "FINUP_DEBUG_API_TOKEN"))

        XCTAssertThrowsError(try store.save(baseURLString: "http://finup.example.com", token: "tok_live_12345")) { error in
            XCTAssertEqual(error as? VoiceAPIError, .insecureEndpoint)
        }
        XCTAssertThrowsError(try store.save(baseURLString: "https://finup.example.com", token: "   ")) { error in
            XCTAssertEqual(error as? VoiceAPIError, .missingConfiguration)
        }

        try store.clear()
        XCTAssertNil(try store.load())

        let fallbackStore = KeychainVoiceCredentialsStore(
            service: service,
            environment: [
                "FINUP_API_BASE_URL": "https://fallback.example.com",
                "FINUP_API_TOKEN": "fallback-token"
            ],
            infoDictionary: [:]
        )
        let fallbackLoaded = try fallbackStore.load()
        XCTAssertEqual(fallbackLoaded?.baseURL.absoluteString, "https://fallback.example.com")
        XCTAssertEqual(fallbackLoaded?.token, "fallback-token")
    }

    func testAPIClient200MapsTranscriptDraftAndNormalizesDates() async throws {
        let fixedNow = SpendingSummary.calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 15))!
        let session = MockURLSession()
        session.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://finup.example.com/v1/voice-entries")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-abc")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "audio/m4a")
            XCTAssertEqual(request.timeoutInterval, 25)
            XCTAssertEqual(request.httpBody, Data([0x01, 0x02, 0x03]))

            let body = """
            {
              "transcript": "gastei quinze reais na padaria",
              "entry": {
                "kind": "expense",
                "amount": "15.00",
                "description": "Padaria",
                "date": "2026-11-15"
              }
            }
            """
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data(body.utf8), response)
        }

        let credentialsStore = StubCredentialsStore(
            credentials: VoiceAPICredentials(
                baseURL: URL(string: "https://finup.example.com")!,
                token: "token-abc"
            )
        )
        let client = HTTPVoiceAPIClient(credentialsStore: credentialsStore, session: session, now: { fixedNow })
        let result = try await client.interpret(audioData: Data([0x01, 0x02, 0x03]), mimeType: "audio/m4a")

        XCTAssertEqual(result.transcript, "gastei quinze reais na padaria")
        XCTAssertEqual(result.draft.kind, .expense)
        XCTAssertEqual(result.draft.amount, Decimal(string: "15.00"))
        XCTAssertEqual(result.draft.signedAmount, Decimal(string: "-15.00"))
        XCTAssertEqual(result.draft.description, "Padaria")
        let expectedDate = SpendingSummary.calendar.date(from: DateComponents(year: 2026, month: 11, day: 15))
        XCTAssertEqual(result.draft.date, expectedDate)
    }

    func testAPIClient200FallsBackToTodayWhenDateIsNullOrOutOfBounds() async throws {
        let fixedNow = SpendingSummary.calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 12))!
        let session = MockURLSession()
        session.handler = { request in
            let body = """
            {
              "transcript": "recebi pix de duzentos reais",
              "entry": {
                "kind": "income",
                "amount": "200.00",
                "description": "Pix recebido",
                "date": "1998-05-10"
              }
            }
            """
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }

        let credentialsStore = StubCredentialsStore(
            credentials: VoiceAPICredentials(
                baseURL: URL(string: "https://finup.example.com")!,
                token: "token-abc"
            )
        )
        let client = HTTPVoiceAPIClient(credentialsStore: credentialsStore, session: session, now: { fixedNow })
        let result = try await client.interpret(audioData: Data([0xAA]), mimeType: "audio/m4a")

        XCTAssertEqual(result.draft.kind, .income)
        XCTAssertEqual(result.draft.signedAmount, Decimal(string: "200.00"))
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = .current
        let localDay = localCalendar.dateComponents([.year, .month, .day], from: fixedNow)
        let expectedFallbackDate = SpendingSummary.calendar.date(
            from: DateComponents(year: localDay.year, month: localDay.month, day: localDay.day)
        )
        XCTAssertEqual(result.draft.date, expectedFallbackDate)
    }

    func testAPIClient422NotAnEntryPreservesTranscript() async {
        let session = MockURLSession()
        session.handler = { request in
            let body = #"{"error":"not_an_entry","transcript":"alô testando um dois três"}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
        let client = HTTPVoiceAPIClient(
            credentialsStore: StubCredentialsStore(
                credentials: VoiceAPICredentials(baseURL: URL(string: "https://finup.example.com")!, token: "tok")
            ),
            session: session
        )

        do {
            _ = try await client.interpret(audioData: Data([0x01]), mimeType: "audio/m4a")
            XCTFail("Expected notAnEntry error")
        } catch let error as VoiceAPIError {
            XCTAssertEqual(error, .notAnEntry(transcript: "alô testando um dois três"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testAPIClient422AudioTooLongMapsSecondsAndMax() async {
        let session = MockURLSession()
        session.handler = { request in
            let body = #"{"error":"audio_too_long","seconds":16.25,"max":15}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
        let client = HTTPVoiceAPIClient(
            credentialsStore: StubCredentialsStore(
                credentials: VoiceAPICredentials(baseURL: URL(string: "https://finup.example.com")!, token: "tok")
            ),
            session: session
        )

        do {
            _ = try await client.interpret(audioData: Data([0x01]), mimeType: "audio/m4a")
            XCTFail("Expected audioTooLong error")
        } catch let error as VoiceAPIError {
            XCTAssertEqual(error, .audioTooLong(seconds: 16.25, max: 15))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testAPIClientMapsStatusCodesSizeLimitAndCancellation() async throws {
        let credentials = VoiceAPICredentials(baseURL: URL(string: "https://finup.example.com")!, token: "tok")
        let cases: [(Int, VoiceAPIError)] = [
            (401, .unauthorized),
            (413, .audioTooLarge),
            (415, .unsupportedMediaType),
            (400, .invalidAudio),
            (502, .serverUnavailable)
        ]

        for (statusCode, expectedError) in cases {
            let session = MockURLSession()
            session.handler = { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"error":"failed"}"#.utf8), response)
            }
            let client = HTTPVoiceAPIClient(
                credentialsStore: StubCredentialsStore(credentials: credentials),
                session: session
            )
            do {
                _ = try await client.interpret(audioData: Data([0x01]), mimeType: "audio/m4a")
                XCTFail("Expected \(expectedError) for status \(statusCode)")
            } catch let error as VoiceAPIError {
                XCTAssertEqual(error, expectedError)
            }
        }

        // > 1 MB rejected before hitting the network
        let unusedSession = MockURLSession()
        unusedSession.handler = { _ in
            XCTFail("Network should not be called when audio exceeds 1 MB")
            throw URLError(.unknown)
        }
        let oversizedClient = HTTPVoiceAPIClient(
            credentialsStore: StubCredentialsStore(credentials: credentials),
            session: unusedSession
        )
        let oversizedData = Data(count: VoiceRecordingLimits.maxUploadBytes + 1)
        do {
            _ = try await oversizedClient.interpret(audioData: oversizedData, mimeType: "audio/m4a")
            XCTFail("Expected audioTooLarge")
        } catch let error as VoiceAPIError {
            XCTAssertEqual(error, .audioTooLarge)
        }

        // CancellationError must propagate without being swallowed into .networkFailure
        let cancellingSession = MockURLSession()
        cancellingSession.handler = { _ in
            throw CancellationError()
        }
        let cancellingClient = HTTPVoiceAPIClient(
            credentialsStore: StubCredentialsStore(credentials: credentials),
            session: cancellingSession
        )
        do {
            _ = try await cancellingClient.interpret(audioData: Data([0x01]), mimeType: "audio/m4a")
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    @MainActor
    func testCoreDataVoiceEntryStorePersistsReopensSQLiteAndDeduplicatesByUUID() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let sqliteURL = folder.appendingPathComponent("finup-voice.sqlite")
        let persistence = PersistenceController(storeURL: sqliteURL)
        let store = CoreDataVoiceEntryStore(container: persistence.container)

        let rawDate = SpendingSummary.calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 18, minute: 45))!
        let expenseID = UUID()
        let expenseDraft = VoiceEntryDraft(
            id: expenseID,
            kind: .expense,
            amount: Decimal(string: "45.90")!,
            description: "  Padaria Central  ",
            date: rawDate,
            transcript: "gastei 45 e 90 na padaria central"
        )
        let incomeID = UUID()
        let incomeDraft = VoiceEntryDraft(
            id: incomeID,
            kind: .income,
            amount: Decimal(string: "1200.00")!,
            description: "Freelance",
            date: rawDate,
            transcript: "recebi 1200 de freelance"
        )

        try await store.save(expenseDraft)
        try await store.save(expenseDraft) // Idempotent retry with same UUID
        try await store.save(incomeDraft)

        for persistentStore in persistence.container.persistentStoreCoordinator.persistentStores {
            try persistence.container.persistentStoreCoordinator.remove(persistentStore)
        }

        let reopened = PersistenceController(storeURL: sqliteURL)
        let reopenedStore = CoreDataVoiceEntryStore(container: reopened.container)
        try await reopenedStore.save(expenseDraft) // Still idempotent after reopening SQLite

        let request = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
        request.sortDescriptors = [NSSortDescriptor(key: "transactionDescription", ascending: true)]
        let rows = try reopened.container.viewContext.fetch(request)
        XCTAssertEqual(rows.count, 2)

        let freelance = try XCTUnwrap(rows.first { $0.id == incomeID })
        XCTAssertEqual(freelance.amount?.decimalValue, Decimal(string: "1200.00"))
        XCTAssertEqual(freelance.bankName, "Voz")
        XCTAssertNil(freelance.accountLabel)
        XCTAssertEqual(freelance.currencyCode, "BRL")
        XCTAssertNil(freelance.rawLine)
        XCTAssertEqual(freelance.importBatchID, VoiceBatchConstants.batchID)
        XCTAssertEqual(freelance.externalIdentifier, incomeID.uuidString.lowercased())
        XCTAssertEqual(freelance.dedupeKey, "voice:\(incomeID.uuidString.lowercased())")

        let padaria = try XCTUnwrap(rows.first { $0.id == expenseID })
        XCTAssertEqual(padaria.amount?.decimalValue, Decimal(string: "-45.90"))
        XCTAssertEqual(padaria.transactionDescription, "Padaria Central")
        XCTAssertEqual(padaria.bankName, "Voz")
        XCTAssertNil(padaria.accountLabel)
        XCTAssertEqual(padaria.currencyCode, "BRL")
        XCTAssertNil(padaria.rawLine)
        XCTAssertEqual(padaria.importBatchID, VoiceBatchConstants.batchID)
        XCTAssertEqual(padaria.externalIdentifier, expenseID.uuidString.lowercased())
        XCTAssertEqual(padaria.dedupeKey, "voice:\(expenseID.uuidString.lowercased())")
        let expectedNormalizedDate = SpendingSummary.calendar.date(from: DateComponents(year: 2026, month: 11, day: 17))
        XCTAssertEqual(padaria.date, expectedNormalizedDate)

        for persistentStore in reopened.container.persistentStoreCoordinator.persistentStores {
            try reopened.container.persistentStoreCoordinator.remove(persistentStore)
        }
    }

    @MainActor
    func testCoreDataVoiceEntryStoreRejectsInvalidDraftAndUnavailableStore() async throws {
        let persistence = PersistenceController(inMemory: true)
        let store = CoreDataVoiceEntryStore(container: persistence.container)
        let date = SpendingSummary.calendar.date(from: DateComponents(year: 2026, month: 11, day: 17))!

        let invalidDrafts = [
            VoiceEntryDraft(kind: .expense, amount: 0, description: "Padaria", date: date, transcript: "x"),
            VoiceEntryDraft(kind: .expense, amount: -10, description: "Padaria", date: date, transcript: "x"),
            VoiceEntryDraft(kind: .expense, amount: Decimal(10_000_000), description: "Padaria", date: date, transcript: "x"),
            VoiceEntryDraft(kind: .expense, amount: 10, description: "   ", date: date, transcript: "x"),
            VoiceEntryDraft(kind: .expense, amount: 10, description: "Padaria | Centro", date: date, transcript: "x"),
            VoiceEntryDraft(kind: .expense, amount: 10, description: String(repeating: "a", count: 141), date: date, transcript: "x")
        ]

        for draft in invalidDrafts {
            XCTAssertFalse(draft.isValid)
            do {
                try await store.save(draft)
                XCTFail("Expected invalidDraft error for \(draft)")
            } catch let error as VoiceEntryStoreError {
                XCTAssertEqual(error, .invalidDraft)
            }
        }

        for persistentStore in persistence.container.persistentStoreCoordinator.persistentStores {
            try persistence.container.persistentStoreCoordinator.remove(persistentStore)
        }
        let validDraft = VoiceEntryDraft(kind: .expense, amount: 25, description: "Almoço", date: date, transcript: "almoço 25")
        do {
            try await store.save(validDraft)
            XCTFail("Expected storeUnavailable error")
        } catch let error as VoiceEntryStoreError {
            XCTAssertEqual(error, .storeUnavailable)
        }
    }

    func testRemoveStaleRecordingsDeletesOnlyVoiceM4AFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-cleanup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let stale1 = folder.appendingPathComponent("finup-voice-\(UUID().uuidString.lowercased()).m4a")
        let stale2 = folder.appendingPathComponent("finup-voice-old.m4a")
        let keepTxt = folder.appendingPathComponent("finup-voice-notes.txt")
        let keepOtherM4A = folder.appendingPathComponent("other-audio.m4a")

        for file in [stale1, stale2, keepTxt, keepOtherM4A] {
            try Data([0x00]).write(to: file)
        }

        AVVoiceAudioRecorder.removeStaleRecordings(in: folder)

        XCTAssertFalse(FileManager.default.fileExists(atPath: stale1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale2.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keepTxt.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keepOtherM4A.path))
    }

    @MainActor
    func testRecorderRejectsConcurrentStopRecordingIgnoresStaleRecorderAndCleansUpOnDeinit() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: VoiceRecordingLimits.sampleRate,
            AVNumberOfChannelsKey: VoiceRecordingLimits.channels,
            AVEncoderBitRateKey: VoiceRecordingLimits.bitRate
        ]
        let fileURL1 = folder.appendingPathComponent("finup-voice-1.m4a")
        let fileURL2 = folder.appendingPathComponent("finup-voice-2.m4a")
        let dummy1 = try AVAudioRecorder(url: fileURL1, settings: settings)
        let dummy2 = try AVAudioRecorder(url: fileURL2, settings: settings)
        try Data([0xAA, 0xBB, 0xCC]).write(to: fileURL1)

        let voiceRecorder = AVVoiceAudioRecorder(temporaryDirectory: folder)
        voiceRecorder.stopRecorderAction = { _ in }
        voiceRecorder.simulateActiveRecordingForTesting(recorder: dummy1, fileURL: fileURL1)

        // Stale callback from a different AVAudioRecorder instance must be ignored
        voiceRecorder.completeRecording(from: dummy2, successfully: true)
        XCTAssertTrue(voiceRecorder.isRecording)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL1.path))

        // First stopRecording() suspends awaiting delegate callback; concurrent second call must throw .notRecording
        let firstStopTask = Task { @MainActor in
            try await voiceRecorder.stopRecording()
        }
        await Task.yield()

        do {
            _ = try await voiceRecorder.stopRecording()
            XCTFail("Expected second concurrent stopRecording() to throw .notRecording")
        } catch let error as VoiceRecorderError {
            XCTAssertEqual(error, .notRecording)
        }

        voiceRecorder.completeRecording(from: dummy1, successfully: true)
        let recordedData = try await firstStopTask.value
        XCTAssertEqual(recordedData, Data([0xAA, 0xBB, 0xCC]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL1.path))

        // Deinit cleanup: deletes pending temp file when recorder is deallocated during active recording
        let deinitFileURL = folder.appendingPathComponent("finup-voice-deinit.m4a")
        try Data([0x01]).write(to: deinitFileURL)
        var ephemeralRecorder: AVVoiceAudioRecorder? = AVVoiceAudioRecorder(temporaryDirectory: folder)
        ephemeralRecorder?.stopRecorderAction = { _ in }
        ephemeralRecorder?.simulateActiveRecordingForTesting(recorder: dummy2, fileURL: deinitFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: deinitFileURL.path))
        ephemeralRecorder = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: deinitFileURL.path))
    }

    func testHeaderHygieneRejectsNewlinesAndRedirectDelegateBlocksRedirects() async throws {
        // (b) mimeType with newline rejected with .unsupportedMediaType
        let credentials = VoiceAPICredentials(baseURL: URL(string: "https://finup.example.com")!, token: "tok")
        let session = MockURLSession()
        session.handler = { _ in
            XCTFail("Session must not be called when mimeType contains newline")
            throw URLError(.unknown)
        }
        let client = HTTPVoiceAPIClient(
            credentialsStore: StubCredentialsStore(credentials: credentials),
            session: session
        )
        do {
            _ = try await client.interpret(audioData: Data([0x01]), mimeType: "audio/m4a\r\nX-Injected: 1")
            XCTFail("Expected unsupportedMediaType for newline in mimeType")
        } catch let error as VoiceAPIError {
            XCTAssertEqual(error, .unsupportedMediaType)
        }

        // (c) Keychain decode rejects token containing newline
        let store = KeychainVoiceCredentialsStore(
            service: "com.igorpr.finup.tests.\(UUID().uuidString)",
            environment: [:],
            infoDictionary: [:]
        )
        let corruptedJSON = #"{"baseURL":"https://finup.example.com","token":"tok_abc\r\nX-Evil: 1"}"#
        XCTAssertThrowsError(try store.decodeCredentials(from: Data(corruptedJSON.utf8))) { error in
            XCTAssertEqual(error as? VoiceAPIError, .missingConfiguration)
        }

        // (d) NoRedirectSessionDelegate refuses HTTP redirects (calls completionHandler(nil))
        let delegate = NoRedirectSessionDelegate()
        let ephemeralSession = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { ephemeralSession.invalidateAndCancel() }
        let originalURL = URL(string: "https://finup.example.com/v1/voice-entries")!
        let redirectURL = URL(string: "http://evil.example.com/v1/voice-entries")!
        let task = ephemeralSession.dataTask(with: originalURL)
        let response = HTTPURLResponse(
            url: originalURL,
            statusCode: 302,
            httpVersion: "HTTP/1.1",
            headerFields: ["Location": redirectURL.absoluteString]
        )!
        let redirectedRequest: URLRequest? = await withCheckedContinuation { continuation in
            delegate.urlSession(
                ephemeralSession,
                task: task,
                willPerformHTTPRedirection: response,
                newRequest: URLRequest(url: redirectURL)
            ) { allowedRequest in
                continuation.resume(returning: allowedRequest)
            }
        }
        XCTAssertNil(redirectedRequest)
    }
}

private struct StubCredentialsStore: VoiceCredentialsStoring {
    let credentials: VoiceAPICredentials?

    func load() throws -> VoiceAPICredentials? {
        credentials
    }

    func save(baseURLString: String, token: String) throws {}
    func clear() throws {}
}

private final class MockURLSession: URLSessioning, @unchecked Sendable {
    var handler: ((URLRequest) throws -> (Data, URLResponse))?

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let handler else {
            throw URLError(.badServerResponse)
        }
        return try handler(request)
    }
}
