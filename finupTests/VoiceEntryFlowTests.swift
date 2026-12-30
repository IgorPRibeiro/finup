import CoreData
import Foundation
import XCTest
@testable import finup

@MainActor
final class VoiceEntryFlowTests: XCTestCase {
    private let utc = SpendingSummary.calendar

    private func utcDay(_ year: Int, _ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testCompleteFlowRecord200EditSaveAndPostsStatementImportedNotification() async throws {
        let recorder = MockVoiceAudioRecorder()
        let recordedData = Data([0x11, 0x22, 0x33, 0x44])
        recorder.stopResult = .success(recordedData)

        let draftDate = utcDay(2026, 11, 16)
        let apiClient = MockVoiceAPIClient()
        apiClient.handlers = [
            { data, mimeType in
                XCTAssertEqual(data, recordedData)
                XCTAssertEqual(mimeType, "audio/m4a")
                let draft = VoiceEntryDraft(
                    kind: .expense,
                    amount: Decimal(string: "45.90")!,
                    description: "Padaria",
                    date: draftDate,
                    transcript: "gastei 45 e 90 na padaria ontem"
                )
                return VoiceInterpretResult(transcript: draft.transcript, draft: draft)
            }
        ]

        let credentialsStore = InMemoryCredentialsStore()
        let entryStore = SpyVoiceEntryStore()
        let center = NotificationCenter()

        var receivedOnMainThread = false
        let expectation = expectation(description: "StatementImported posted")
        let token = center.addObserver(forName: Notification.Name("StatementImported"), object: nil, queue: nil) { _ in
            receivedOnMainThread = Thread.isMainThread
            expectation.fulfill()
        }
        defer { center.removeObserver(token) }

        let flow = VoiceEntryFlow(
            recorder: recorder,
            apiClient: apiClient,
            credentialsStore: credentialsStore,
            entryStore: entryStore,
            notificationCenter: center
        )

        await flow.startRecording()
        XCTAssertEqual(flow.phase, .recording)

        await flow.finishRecording()
        guard case .review(let initialDraft) = flow.phase else {
            return XCTFail("Expected review phase, got \(flow.phase)")
        }
        XCTAssertEqual(initialDraft.description, "Padaria")
        XCTAssertEqual(initialDraft.amount, Decimal(string: "45.90"))
        XCTAssertEqual(flow.amountText, "45,90")
        XCTAssertFalse(flow.hasPendingAudio)

        flow.updateDraftKind(.income)
        flow.updateAmountText("120,50")
        flow.updateDescription("Reembolso Padaria")

        let saved = await flow.saveDraft()
        XCTAssertTrue(saved)
        XCTAssertTrue(flow.didSave)
        await fulfillment(of: [expectation], timeout: 1.0)
        XCTAssertTrue(receivedOnMainThread)

        XCTAssertEqual(entryStore.savedDrafts.count, 1)
        let savedDraft = try XCTUnwrap(entryStore.savedDrafts.first)
        XCTAssertEqual(savedDraft.kind, .income)
        XCTAssertEqual(savedDraft.amount, Decimal(string: "120.50"))
        XCTAssertEqual(savedDraft.signedAmount, Decimal(string: "120.50"))
        XCTAssertEqual(savedDraft.description, "Reembolso Padaria")
        XCTAssertEqual(savedDraft.date, draftDate)
    }

    func testNotAnEntry422ExposesTranscriptAndManualFallbackPreFillsReview() async {
        let recorder = MockVoiceAudioRecorder()
        recorder.stopResult = .success(Data([0x01, 0x02]))

        let apiClient = MockVoiceAPIClient()
        apiClient.handlers = [
            { _, _ in
                throw VoiceAPIError.notAnEntry(transcript: "fui ao mercado | comprei frutas")
            }
        ]

        let flow = VoiceEntryFlow(
            recorder: recorder,
            apiClient: apiClient,
            credentialsStore: InMemoryCredentialsStore(),
            entryStore: SpyVoiceEntryStore(),
            notificationCenter: NotificationCenter()
        )

        await flow.startRecording()
        await flow.finishRecording()

        XCTAssertEqual(flow.phase, .notAnEntry(transcript: "fui ao mercado | comprei frutas"))
        XCTAssertFalse(flow.hasPendingAudio)

        flow.startManualEntry(fromTranscript: "fui ao mercado | comprei frutas")
        guard case .review(let manualDraft) = flow.phase else {
            return XCTFail("Expected review phase after manual fallback")
        }
        XCTAssertEqual(manualDraft.transcript, "fui ao mercado | comprei frutas")
        XCTAssertEqual(manualDraft.description, "fui ao mercado   comprei frutas")
        XCTAssertEqual(manualDraft.amount, 0)
        XCTAssertFalse(manualDraft.isValid)

        flow.updateAmountText("32,40")
        XCTAssertTrue(flow.canSaveDraft)
    }

    func testMissingConfigurationAndUnauthorizedPreserveAudioForRetryAfterSavingCredentials() async throws {
        let recorder = MockVoiceAudioRecorder()
        let audioBytes = Data([0xAA, 0xBB, 0xCC, 0xDD])
        recorder.stopResult = .success(audioBytes)

        let expectedDraft = VoiceEntryDraft(
            kind: .expense,
            amount: Decimal(string: "28.00")!,
            description: "Uber",
            date: utcDay(2026, 11, 17),
            transcript: "28 reais de uber"
        )

        let apiClient = MockVoiceAPIClient()
        apiClient.handlers = [
            { data, _ in
                XCTAssertEqual(data, audioBytes)
                throw VoiceAPIError.missingConfiguration
            },
            { data, _ in
                XCTAssertEqual(data, audioBytes)
                throw VoiceAPIError.unauthorized
            },
            { data, _ in
                XCTAssertEqual(data, audioBytes)
                return VoiceInterpretResult(transcript: expectedDraft.transcript, draft: expectedDraft)
            }
        ]

        let credentialsStore = InMemoryCredentialsStore()
        let flow = VoiceEntryFlow(
            recorder: recorder,
            apiClient: apiClient,
            credentialsStore: credentialsStore,
            entryStore: SpyVoiceEntryStore(),
            notificationCenter: NotificationCenter()
        )

        await flow.startRecording()
        await flow.finishRecording()

        guard case .error(let missingIssue) = flow.phase else {
            return XCTFail("Expected missing configuration error, got \(flow.phase)")
        }
        XCTAssertEqual(missingIssue.primaryAction, .configureAPI)
        XCTAssertTrue(flow.hasPendingAudio)

        // Saving credentials with an initial bad token automatically retries with preserved audio
        let firstSave = await flow.saveCredentials(baseURLString: "https://finup.example.com", token: "expired-token")
        XCTAssertTrue(firstSave)
        XCTAssertEqual(apiClient.receivedAudio.count, 2)
        guard case .error(let unauthorizedIssue) = flow.phase else {
            return XCTFail("Expected 401 unauthorized error, got \(flow.phase)")
        }
        XCTAssertEqual(unauthorizedIssue.primaryAction, .configureAPI)
        XCTAssertTrue(flow.hasPendingAudio)

        // Updating token automatically retries the exact same preserved audio and succeeds
        let secondSave = await flow.saveCredentials(baseURLString: "https://finup.example.com", token: "valid-token")
        XCTAssertTrue(secondSave)
        XCTAssertEqual(apiClient.receivedAudio.count, 3)
        XCTAssertEqual(apiClient.receivedAudio, [audioBytes, audioBytes, audioBytes])
        XCTAssertFalse(flow.hasPendingAudio)
        XCTAssertEqual(flow.phase, .review(expectedDraft))
        XCTAssertEqual(try credentialsStore.load()?.token, "valid-token")
    }

    func testDateConversionBetweenUTCMidnightAndLocalDayHasNoTimezoneDrift() throws {
        var saoPaulo = Calendar(identifier: .gregorian)
        saoPaulo.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))

        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))

        let targetUTCMidnight = utcDay(2026, 11, 17)

        for localCalendar in [saoPaulo, tokyo, utc] {
            let pickerDate = VoiceEntryFlow.localPickerDate(fromUTCMidnight: targetUTCMidnight, localCalendar: localCalendar)
            let localParts = localCalendar.dateComponents([.year, .month, .day], from: pickerDate)
            XCTAssertEqual(localParts.year, 2026)
            XCTAssertEqual(localParts.month, 11)
            XCTAssertEqual(localParts.day, 17)

            let roundtrippedUTC = VoiceEntryFlow.utcMidnightDate(fromLocalPicker: pickerDate, localCalendar: localCalendar)
            XCTAssertEqual(roundtrippedUTC, targetUTCMidnight)
        }

        // Also test late-evening local time in UTC-3 (which is already next day in UTC)
        let lateEveningSP = try XCTUnwrap(
            saoPaulo.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 23, minute: 30))
        )
        XCTAssertEqual(
            VoiceEntryFlow.utcMidnightDate(fromLocalPicker: lateEveningSP, localCalendar: saoPaulo),
            utcDay(2026, 11, 17)
        )
    }

    func testFinanceStoreBatchesIgnoresVoiceEntriesAndMarksIsVoiceEntry() {
        let statementBatch = UUID()
        let day = utcDay(2026, 11, 17)

        let voiceMovement = Movement(
            id: .local(NSManagedObjectID()),
            date: day,
            amount: -45,
            title: "Padaria",
            bankName: VoiceBatchConstants.bankName,
            accountLabel: nil,
            batchID: VoiceBatchConstants.batchID,
            importedAt: Date()
        )
        let statementMovement = Movement(
            id: .local(NSManagedObjectID()),
            date: day,
            amount: -120,
            title: "Mercado",
            bankName: "Nubank",
            accountLabel: "Conta",
            batchID: statementBatch,
            importedAt: Date()
        )

        XCTAssertTrue(voiceMovement.isVoiceEntry)
        XCTAssertFalse(statementMovement.isVoiceEntry)

        let batches = FinanceStore.batches([voiceMovement, statementMovement])
        XCTAssertEqual(batches.map(\.id), [statementBatch])
        XCTAssertEqual(batches.first?.count, 1)
    }

    func testDraftValidationBlocksPipesAndExcessLengthAndParsesBRL() {
        let draft = VoiceEntryDraft(
            kind: .expense,
            amount: Decimal(string: "10.00")!,
            description: "Café",
            date: utcDay(2026, 11, 17),
            transcript: "10 reais de café"
        )
        let flow = VoiceEntryFlow(
            recorder: MockVoiceAudioRecorder(),
            apiClient: MockVoiceAPIClient(),
            credentialsStore: InMemoryCredentialsStore(),
            entryStore: SpyVoiceEntryStore(),
            notificationCenter: NotificationCenter()
        )
        flow.startManualEntry(fromTranscript: draft.transcript)
        flow.updateAmountText("1.234,56")
        XCTAssertEqual(flow.reviewDraft?.amount, Decimal(string: "1234.56"))
        XCTAssertTrue(flow.canSaveDraft)

        flow.updateDescription("Café | Padaria")
        XCTAssertNotNil(flow.descriptionValidationError)
        XCTAssertFalse(flow.canSaveDraft)

        flow.updateDescription(String(repeating: "a", count: VoiceRecordingLimits.maxDescriptionLength + 1))
        XCTAssertNotNil(flow.descriptionValidationError)
        XCTAssertFalse(flow.canSaveDraft)

        XCTAssertEqual(VoiceEntryFlow.formatDuration(0), "00:00 / 00:15")
        XCTAssertEqual(VoiceEntryFlow.formatDuration(15), "00:15 / 00:15")
    }

    func testPermissionDeniedAndAudioTooLongStates() async {
        let deniedRecorder = MockVoiceAudioRecorder()
        deniedRecorder.permission = .denied

        let deniedFlow = VoiceEntryFlow(
            recorder: deniedRecorder,
            apiClient: MockVoiceAPIClient(),
            credentialsStore: InMemoryCredentialsStore(),
            entryStore: SpyVoiceEntryStore(),
            notificationCenter: NotificationCenter()
        )
        await deniedFlow.startRecording()
        XCTAssertEqual(deniedFlow.phase, .permissionDenied)

        let recorder = MockVoiceAudioRecorder()
        recorder.stopResult = .success(Data([0x01]))
        let apiClient = MockVoiceAPIClient()
        apiClient.handlers = [{ _, _ in throw VoiceAPIError.audioTooLong(seconds: 16.4, max: 15) }]

        let tooLongFlow = VoiceEntryFlow(
            recorder: recorder,
            apiClient: apiClient,
            credentialsStore: InMemoryCredentialsStore(),
            entryStore: SpyVoiceEntryStore(),
            notificationCenter: NotificationCenter()
        )
        await tooLongFlow.startRecording()
        await tooLongFlow.finishRecording()

        guard case .error(let issue) = tooLongFlow.phase else {
            return XCTFail("Expected audioTooLong error")
        }
        XCTAssertEqual(issue.primaryAction, .recordAgain)
        XCTAssertTrue(issue.message.contains("15"))
        XCTAssertFalse(tooLongFlow.hasPendingAudio)
    }

    func testConcurrentFinishRecordingCallsStopRecordingAndUploadExactlyOnce() async {
        let recorder = SuspendedMockVoiceAudioRecorder()
        let audioBytes = Data([0x55, 0x66, 0x77])
        let expectedDraft = VoiceEntryDraft(
            kind: .expense,
            amount: Decimal(string: "19.90")!,
            description: "Café",
            date: utcDay(2026, 11, 17),
            transcript: "19 e 90 de café"
        )
        let apiClient = MockVoiceAPIClient()
        apiClient.handlers = [
            { data, _ in
                XCTAssertEqual(data, audioBytes)
                return VoiceInterpretResult(transcript: expectedDraft.transcript, draft: expectedDraft)
            }
        ]

        let flow = VoiceEntryFlow(
            recorder: recorder,
            apiClient: apiClient,
            credentialsStore: InMemoryCredentialsStore(),
            entryStore: SpyVoiceEntryStore(),
            notificationCenter: NotificationCenter()
        )

        await flow.startRecording()
        XCTAssertEqual(flow.phase, .recording)
        XCTAssertFalse(flow.isStoppingRecording)

        let stopEntered = expectation(description: "stopRecording entered")
        recorder.onStopEntered = { stopEntered.fulfill() }

        let firstFinish = Task { await flow.finishRecording() }
        await fulfillment(of: [stopEntered], timeout: 1.0)

        XCTAssertTrue(flow.isStoppingRecording)
        XCTAssertEqual(recorder.stopCallCount, 1)

        // Second concurrent call while first stopRecording() is suspended must be ignored
        let secondFinish = Task { await flow.finishRecording() }
        await secondFinish.value
        XCTAssertEqual(recorder.stopCallCount, 1)

        recorder.resumeStop(with: .success(audioBytes))
        await firstFinish.value

        XCTAssertFalse(flow.isStoppingRecording)
        XCTAssertEqual(recorder.stopCallCount, 1)
        XCTAssertEqual(apiClient.receivedAudio.count, 1)
        XCTAssertEqual(flow.phase, .review(expectedDraft))
    }
}

// MARK: - Test Doubles

@MainActor
private final class SuspendedMockVoiceAudioRecorder: VoiceAudioRecording {
    var isRecording = false
    private(set) var stopCallCount = 0
    var onStopEntered: (() -> Void)?
    private var continuation: CheckedContinuation<Data, Error>?

    func permissionState() -> MicrophonePermissionState { .granted }
    func requestPermission() async -> Bool { true }

    func startRecording(onAutoStop: @escaping @MainActor (Result<Data, Error>) -> Void) throws {
        isRecording = true
    }

    func stopRecording() async throws -> Data {
        stopCallCount += 1
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.onStopEntered?()
        }
    }

    func resumeStop(with result: Result<Data, Error>) {
        isRecording = false
        continuation?.resume(with: result)
        continuation = nil
    }

    func cancelRecording() {
        isRecording = false
        continuation?.resume(throwing: CancellationError())
        continuation = nil
    }
}

@MainActor
private final class MockVoiceAudioRecorder: VoiceAudioRecording {
    var isRecording = false
    var permission: MicrophonePermissionState = .granted
    var requestPermissionResult = true
    var stopResult: Result<Data, Error> = .success(Data([0x01]))
    var cancelCount = 0

    func permissionState() -> MicrophonePermissionState {
        permission
    }

    func requestPermission() async -> Bool {
        if requestPermissionResult {
            permission = .granted
        } else {
            permission = .denied
        }
        return requestPermissionResult
    }

    func startRecording(onAutoStop: @escaping @MainActor (Result<Data, Error>) -> Void) throws {
        guard permission == .granted else {
            throw VoiceRecorderError.permissionDenied
        }
        isRecording = true
    }

    func stopRecording() async throws -> Data {
        isRecording = false
        return try stopResult.get()
    }

    func cancelRecording() {
        isRecording = false
        cancelCount += 1
    }
}

@MainActor
private final class MockVoiceAPIClient: VoiceAPIClientProtocol, @unchecked Sendable {
    var handlers: [(Data, String) async throws -> VoiceInterpretResult] = []
    private(set) var receivedAudio: [Data] = []
    private var nextIndex = 0

    func interpret(audioData: Data, mimeType: String) async throws -> VoiceInterpretResult {
        receivedAudio.append(audioData)
        guard nextIndex < handlers.count else {
            throw VoiceAPIError.serverUnavailable
        }
        let handler = handlers[nextIndex]
        nextIndex += 1
        return try await handler(audioData, mimeType)
    }
}

private final class InMemoryCredentialsStore: VoiceCredentialsStoring, @unchecked Sendable {
    private var stored: VoiceAPICredentials?

    func load() throws -> VoiceAPICredentials? {
        stored
    }

    func save(baseURLString: String, token: String) throws {
        let url = try VoiceEndpointValidator.validate(baseURLString: baseURLString)
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isNewline) else {
            throw VoiceAPIError.missingConfiguration
        }
        stored = VoiceAPICredentials(baseURL: url, token: trimmed)
    }

    func clear() throws {
        stored = nil
    }
}

@MainActor
private final class SpyVoiceEntryStore: VoiceEntrySaving, @unchecked Sendable {
    private(set) var savedDrafts: [VoiceEntryDraft] = []
    var errorToThrow: Error?

    func save(_ draft: VoiceEntryDraft) async throws {
        if let errorToThrow {
            throw errorToThrow
        }
        savedDrafts.append(draft)
    }
}
