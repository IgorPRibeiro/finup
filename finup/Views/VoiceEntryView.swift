//
//  VoiceEntryView.swift
//  finup
//

import SwiftUI
import UIKit

struct VoiceFlowError: Equatable {
    enum PrimaryAction: Equatable {
        case configureAPI
        case retryPendingAudio
        case recordAgain
    }

    let title: String
    let message: String
    let primaryAction: PrimaryAction
    let canRetryPendingAudio: Bool

    static func from(_ error: VoiceAPIError, hasPendingAudio: Bool) -> VoiceFlowError? {
        switch error {
        case .notAnEntry:
            return nil
        case .missingConfiguration:
            return VoiceFlowError(
                title: "API de voz não configurada",
                message: "Configure a URL HTTPS e o Bearer Token para interpretar sua gravação. Seu áudio foi mantido para reenvio.",
                primaryAction: .configureAPI,
                canRetryPendingAudio: hasPendingAudio
            )
        case .insecureEndpoint:
            return VoiceFlowError(
                title: "Endereço da API inválido",
                message: "A URL configurada precisa usar HTTPS (ou localhost em debug). Atualize nas configurações.",
                primaryAction: .configureAPI,
                canRetryPendingAudio: hasPendingAudio
            )
        case .unauthorized:
            return VoiceFlowError(
                title: "Token não autorizado (401)",
                message: "O Bearer Token foi recusado pelo servidor. Atualize as credenciais para reenviar sua gravação.",
                primaryAction: .configureAPI,
                canRetryPendingAudio: hasPendingAudio
            )
        case .audioTooLarge:
            return VoiceFlowError(
                title: "Áudio muito grande",
                message: "A gravação ultrapassou o limite de 1 MB. Tente falar de forma mais objetiva.",
                primaryAction: .recordAgain,
                canRetryPendingAudio: false
            )
        case .unsupportedMediaType:
            return VoiceFlowError(
                title: "Formato não aceito",
                message: "O servidor não aceitou o formato de áudio enviado.",
                primaryAction: .recordAgain,
                canRetryPendingAudio: false
            )
        case .invalidAudio:
            return VoiceFlowError(
                title: "Áudio inválido",
                message: "Não foi possível decodificar o áudio enviado. Tente gravar novamente.",
                primaryAction: .recordAgain,
                canRetryPendingAudio: false
            )
        case .audioTooLong(let seconds, let max):
            let detail = seconds.map { "O áudio enviado tinha \(Int($0.rounded()))s e o limite máximo é de \(max)s." }
                ?? "A gravação ultrapassou o limite máximo de \(max) segundos."
            return VoiceFlowError(
                title: "Gravação passou de \(max)s",
                message: detail,
                primaryAction: .recordAgain,
                canRetryPendingAudio: false
            )
        case .serverUnavailable:
            return VoiceFlowError(
                title: "Servidor indisponível",
                message: "Não foi possível interpretar o lançamento agora. Tente reenviar em instantes.",
                primaryAction: hasPendingAudio ? .retryPendingAudio : .recordAgain,
                canRetryPendingAudio: hasPendingAudio
            )
        case .networkFailure:
            return VoiceFlowError(
                title: "Falha de conexão",
                message: "Verifique sua conexão com a internet e tente reenviar sua gravação.",
                primaryAction: hasPendingAudio ? .retryPendingAudio : .recordAgain,
                canRetryPendingAudio: hasPendingAudio
            )
        }
    }
}

@MainActor
@Observable
final class VoiceEntryFlow {
    enum Phase: Equatable {
        case idle
        case permissionDenied
        case recording
        case sending
        case notAnEntry(transcript: String)
        case review(VoiceEntryDraft)
        case error(VoiceFlowError)
    }

    private(set) var phase: Phase = .idle
    private(set) var elapsedSeconds: TimeInterval = 0
    private(set) var isStoppingRecording = false
    private(set) var isSaving = false
    private(set) var didSave = false
    private(set) var saveErrorMessage: String?
    private(set) var isSaveSessionExpired = false
    private(set) var configuredBaseURL: String?

    var amountText = ""
    var isShowingCredentialsSheet = false
    var credentialsBaseURLInput = ""
    var credentialsTokenInput = ""
    var credentialsFormError: String?

    /// Set when the entry goes to the account; decided once, when the flow starts.
    let account: Account?
    @ObservationIgnored private let sharedAccount: Account?
    @ObservationIgnored private let recorder: any VoiceAudioRecording
    @ObservationIgnored private let apiClient: any VoiceAPIClientProtocol
    @ObservationIgnored private let credentialsStore: any VoiceCredentialsStoring
    @ObservationIgnored private let entryStore: any VoiceEntrySaving
    @ObservationIgnored private let notificationCenter: NotificationCenter
    @ObservationIgnored private var pendingAudioData: Data?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var uploadTask: Task<VoiceInterpretResult, any Error>?

    init(
        recorder: (any VoiceAudioRecording)? = nil,
        apiClient: any VoiceAPIClientProtocol = HTTPVoiceAPIClient(),
        credentialsStore: any VoiceCredentialsStoring = KeychainVoiceCredentialsStore(),
        entryStore: (any VoiceEntrySaving)? = nil,
        notificationCenter: NotificationCenter = .default,
        account: Account? = nil
    ) {
        self.recorder = recorder ?? AVVoiceAudioRecorder()
        self.apiClient = apiClient
        self.credentialsStore = credentialsStore
        sharedAccount = account
        let active = account?.isActive == true ? account : nil
        self.account = active
        self.entryStore = entryStore ?? active.map { AccountVoiceEntryStore(account: $0) } ?? CoreDataVoiceEntryStore()
        self.notificationCenter = notificationCenter
        self.configuredBaseURL = (try? credentialsStore.load())?.baseURL.absoluteString
    }

    deinit {
        timerTask?.cancel()
        uploadTask?.cancel()
    }

    var hasPendingAudio: Bool {
        pendingAudioData != nil
    }

    var formattedElapsedTime: String {
        Self.formatDuration(elapsedSeconds)
    }

    var recordingProgress: Double {
        min(max(elapsedSeconds / VoiceRecordingLimits.maxDurationSeconds, 0), 1)
    }

    var reviewDraft: VoiceEntryDraft? {
        if case .review(let draft) = phase {
            return draft
        }
        return nil
    }

    var isAmountValid: Bool {
        Self.parseBRLAmount(amountText) != nil
    }

    var descriptionValidationError: String? {
        guard let draft = reviewDraft else { return nil }
        if draft.description.contains("|") {
            return "Não use o caractere “|” na descrição."
        }
        if draft.trimmedDescription.count > VoiceRecordingLimits.maxDescriptionLength {
            return "A descrição deve ter no máximo \(VoiceRecordingLimits.maxDescriptionLength) caracteres."
        }
        return nil
    }

    var canSaveDraft: Bool {
        guard let draft = reviewDraft else { return false }
        if account != nil && (isAccountUnavailable || selectedBankID == nil) { return false }
        return draft.isValid && !isSaving
    }

    // MARK: - Account choices

    var isAccountUnavailable: Bool {
        account.map { $0.isUnreadable || $0.state == nil } ?? false
    }

    /// The chosen bank, or the main one.
    var selectedBankID: String? {
        guard let state = account?.state else { return nil }
        if let id = reviewDraft?.bankID, state.banks.contains(where: { $0.id == id }) { return id }
        return state.defaultBankID
    }

    /// Only the categories of the draft's kind (or both).
    var categories: [AccountCategory] {
        let kind: AccountCategory.Kind = reviewDraft?.kind == .income ? .income : .spending
        return account?.state?.categories.filter { $0.kind == kind || $0.kind == .both } ?? []
    }

    /// The user's choice while it fits the kind, else the suggestion.
    var selectedCategoryID: String {
        let fitting = categories
        if let id = reviewDraft?.categoryID, fitting.contains(where: { $0.id == id }) { return id }
        guard let draft = reviewDraft else { return "outros" }
        return AccountRules.guessCategory("\(draft.description) \(draft.transcript)",
                                          kind: draft.kind == .income ? .income : .spending, categories: fitting)
    }

    func updateDraftBank(_ id: String?) {
        guard case .review(var draft) = phase else { return }
        draft.bankID = id
        phase = .review(draft)
    }

    func updateDraftCategory(_ id: String) {
        guard case .review(var draft) = phase else { return }
        draft.categoryID = id
        phase = .review(draft)
    }

    // MARK: - Recording

    func startRecording() async {
        guard !recorder.isRecording else { return }

        switch recorder.permissionState() {
        case .denied:
            phase = .permissionDenied
            return
        case .undetermined:
            let granted = await recorder.requestPermission()
            guard granted else {
                phase = .permissionDenied
                return
            }
        case .granted:
            break
        }

        pendingAudioData = nil
        saveErrorMessage = nil
        elapsedSeconds = 0

        do {
            try recorder.startRecording { [weak self] result in
                self?.handleAutoStop(result)
            }
            phase = .recording
            startTimer()
        } catch let error as VoiceRecorderError {
            handleRecorderError(error)
        } catch {
            phase = .error(Self.unexpectedRecorderError())
        }
    }

    func finishRecording() async {
        stopTimer()
        guard case .recording = phase, !isStoppingRecording else { return }
        isStoppingRecording = true
        defer { isStoppingRecording = false }

        do {
            let data = try await recorder.stopRecording()
            await submitAudio(data)
        } catch is CancellationError {
            phase = .idle
        } catch let error as VoiceRecorderError {
            handleRecorderError(error)
        } catch {
            phase = .error(Self.unexpectedRecorderError())
        }
    }

    func cancelRecording() {
        stopTimer()
        isStoppingRecording = false
        recorder.cancelRecording()
        elapsedSeconds = 0
        pendingAudioData = nil
        phase = .idle
    }

    func resetToIdle() {
        stopTimer()
        cancelUploadTask()
        isStoppingRecording = false
        if recorder.isRecording {
            recorder.cancelRecording()
        }
        elapsedSeconds = 0
        pendingAudioData = nil
        saveErrorMessage = nil
        phase = .idle
    }

    func cancelSending() {
        cancelUploadTask()
        pendingAudioData = nil
        phase = .idle
    }

    func cleanupOnDismiss() {
        stopTimer()
        cancelUploadTask()
        if recorder.isRecording {
            recorder.cancelRecording()
        }
        pendingAudioData = nil
    }

    // MARK: - Upload & Retry

    func retryPendingAudio() async {
        guard let data = pendingAudioData else { return }
        await submitAudio(data)
    }

    func startManualEntry(fromTranscript transcript: String) {
        pendingAudioData = nil
        saveErrorMessage = nil
        let sanitized = transcript
            .replacingOccurrences(of: "|", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let boundedDescription = String(sanitized.prefix(VoiceRecordingLimits.maxDescriptionLength))
        let draft = VoiceEntryDraft(
            kind: .expense,
            amount: 0,
            description: boundedDescription,
            date: FinanceStore.today(),
            transcript: transcript
        )
        amountText = ""
        phase = .review(draft)
    }

    // MARK: - Draft Editing & Save

    func updateDraftKind(_ kind: VoiceEntryKind) {
        guard case .review(var draft) = phase else { return }
        draft.kind = kind
        phase = .review(draft)
    }

    func updateAmountText(_ text: String) {
        amountText = text
        guard case .review(var draft) = phase else { return }
        draft.amount = Self.parseBRLAmount(text) ?? 0
        phase = .review(draft)
    }

    func updateDescription(_ description: String) {
        guard case .review(var draft) = phase else { return }
        draft.description = description
        phase = .review(draft)
    }

    func updateLocalDate(_ localDate: Date, localCalendar: Calendar = .current) {
        guard case .review(var draft) = phase else { return }
        draft.date = Self.utcMidnightDate(fromLocalPicker: localDate, localCalendar: localCalendar)
        phase = .review(draft)
    }

    @discardableResult
    func saveDraft() async -> Bool {
        guard case .review(var draft) = phase, draft.isValid, !isSaving else {
            return false
        }
        if account != nil {
            guard canSaveDraft else { return false }
            draft.bankID = selectedBankID
            draft.categoryID = selectedCategoryID
        } else if sharedAccount?.isActive == true {
            // Started on the iPhone and there is an account now: write to neither.
            saveErrorMessage = AccountStatusView.unreadable
            return false
        }
        isSaving = true
        saveErrorMessage = nil
        isSaveSessionExpired = false
        defer { isSaving = false }

        do {
            try await entryStore.save(draft)
            notificationCenter.post(name: Notification.Name("StatementImported"), object: nil)
            didSave = true
            return true
        } catch let error where account != nil && (error is AccountError || error is AccountWriteProblem) {
            saveErrorMessage = AccountWriteProblem.message(error)
            isSaveSessionExpired = error as? AccountError == .expired
            return false
        } catch VoiceEntryStoreError.invalidDraft {
            saveErrorMessage = "Revise os campos: informe um valor positivo e uma descrição válida (sem “|”)."
            return false
        } catch VoiceEntryStoreError.storeUnavailable {
            saveErrorMessage = "Os dados locais ainda não estão disponíveis. Desbloqueie o aparelho e tente novamente."
            return false
        } catch {
            saveErrorMessage = "Não foi possível salvar o lançamento. Tente novamente."
            return false
        }
    }

    // MARK: - Credentials Configuration

    func openCredentialsSheet() {
        let existing = try? credentialsStore.load()
        configuredBaseURL = existing?.baseURL.absoluteString
        credentialsBaseURLInput = existing?.baseURL.absoluteString ?? ""
        credentialsTokenInput = ""
        credentialsFormError = nil
        isShowingCredentialsSheet = true
    }

    @discardableResult
    func saveCredentials(baseURLString: String, token: String) async -> Bool {
        credentialsFormError = nil
        do {
            try credentialsStore.save(baseURLString: baseURLString, token: token)
            configuredBaseURL = (try? credentialsStore.load())?.baseURL.absoluteString
            isShowingCredentialsSheet = false
            credentialsTokenInput = ""

            if pendingAudioData != nil {
                await retryPendingAudio()
            } else if case .error(let issue) = phase, issue.primaryAction == .configureAPI {
                phase = .idle
            }
            return true
        } catch VoiceAPIError.insecureEndpoint {
            credentialsFormError = "Use uma URL HTTPS válida (ex.: https://api.seudominio.com)."
            return false
        } catch VoiceAPIError.missingConfiguration {
            credentialsFormError = "Informe a URL da API e um Bearer Token válido."
            return false
        } catch {
            credentialsFormError = "Não foi possível salvar as credenciais no Keychain."
            return false
        }
    }

    func clearCredentials() {
        credentialsFormError = nil
        do {
            try credentialsStore.clear()
            configuredBaseURL = nil
            credentialsBaseURLInput = ""
            credentialsTokenInput = ""
        } catch {
            credentialsFormError = "Não foi possível limpar as credenciais salvas."
        }
    }

    // MARK: - Pure Helpers

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let maxSeconds = Int(VoiceRecordingLimits.maxDurationSeconds)
        let clamped = max(0, min(Int(seconds.rounded(.down)), maxSeconds))
        return String(format: "%02d:%02d / %02d:%02d", clamped / 60, clamped % 60, maxSeconds / 60, maxSeconds % 60)
    }

    static func parseBRLAmount(_ raw: String) -> Decimal? {
        let filtered = raw
            .replacingOccurrences(of: "R$", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { $0.isWholeNumber || $0 == "," || $0 == "." }
        guard !filtered.isEmpty else { return nil }

        let normalized: String
        if let lastComma = filtered.lastIndex(of: ","), let lastDot = filtered.lastIndex(of: ".") {
            if lastComma > lastDot {
                normalized = filtered
                    .replacingOccurrences(of: ".", with: "")
                    .replacingOccurrences(of: ",", with: ".")
            } else {
                normalized = filtered.replacingOccurrences(of: ",", with: "")
            }
        } else if filtered.contains(",") {
            let commaCount = filtered.filter { $0 == "," }.count
            guard commaCount == 1 else { return nil }
            normalized = filtered.replacingOccurrences(of: ",", with: ".")
        } else {
            let dotCount = filtered.filter { $0 == "." }.count
            normalized = dotCount > 1 ? filtered.replacingOccurrences(of: ".", with: "") : filtered
        }

        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN,
              value > 0,
              value < Decimal(10_000_000) else {
            return nil
        }
        return value
    }

    static func formatEditableBRL(_ value: Decimal) -> String {
        guard !value.isNaN, value > 0 else { return "" }
        return value.formatted(
            .number
                .precision(.fractionLength(2))
                .grouping(.never)
                .locale(ImportFormat.locale)
        )
    }

    /// Converts a midnight-UTC civil day (`SpendingSummary.calendar`) into local noon
    /// so `DatePicker` never shifts backward/forward across time zones.
    static func localPickerDate(fromUTCMidnight utcDate: Date, localCalendar: Calendar = .current) -> Date {
        let utcComponents = SpendingSummary.calendar.dateComponents([.year, .month, .day], from: utcDate)
        var target = DateComponents()
        target.year = utcComponents.year
        target.month = utcComponents.month
        target.day = utcComponents.day
        target.hour = 12
        target.minute = 0
        target.second = 0
        return localCalendar.date(from: target) ?? utcDate
    }

    /// Converts a `DatePicker` local date back to midnight UTC (`SpendingSummary.calendar`).
    static func utcMidnightDate(fromLocalPicker localDate: Date, localCalendar: Calendar = .current) -> Date {
        let localComponents = localCalendar.dateComponents([.year, .month, .day], from: localDate)
        var target = DateComponents()
        target.year = localComponents.year
        target.month = localComponents.month
        target.day = localComponents.day
        return SpendingSummary.calendar.date(from: target) ?? SpendingSummary.calendar.startOfDay(for: localDate)
    }

    // MARK: - Private

    private func startTimer() {
        stopTimer()
        let startedAt = Date()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self else { return }
                let elapsed = Date().timeIntervalSince(startedAt)
                self.elapsedSeconds = min(elapsed, VoiceRecordingLimits.maxDurationSeconds)
                if elapsed >= VoiceRecordingLimits.maxDurationSeconds {
                    return
                }
            }
        }
    }

    private func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    private func cancelUploadTask() {
        uploadTask?.cancel()
        uploadTask = nil
    }

    private func handleAutoStop(_ result: Result<Data, Error>) {
        stopTimer()
        elapsedSeconds = VoiceRecordingLimits.maxDurationSeconds
        switch result {
        case .success(let data):
            Task { [weak self] in
                await self?.submitAudio(data)
            }
        case .failure(let error):
            if error is CancellationError {
                phase = .idle
            } else if let recorderError = error as? VoiceRecorderError {
                handleRecorderError(recorderError)
            } else {
                phase = .error(Self.unexpectedRecorderError())
            }
        }
    }

    private func submitAudio(_ data: Data) async {
        pendingAudioData = data
        saveErrorMessage = nil
        phase = .sending

        cancelUploadTask()
        let client = apiClient
        let task = Task<VoiceInterpretResult, any Error> {
            try await client.interpret(audioData: data, mimeType: "audio/m4a")
        }
        uploadTask = task

        do {
            let result = try await task.value
            guard !Task.isCancelled else { return }
            uploadTask = nil
            pendingAudioData = nil
            amountText = Self.formatEditableBRL(result.draft.amount)
            phase = .review(result.draft)
        } catch is CancellationError {
            uploadTask = nil
        } catch let apiError as VoiceAPIError {
            uploadTask = nil
            handleAPIError(apiError)
        } catch {
            uploadTask = nil
            handleAPIError(.networkFailure)
        }
    }

    private func handleRecorderError(_ error: VoiceRecorderError) {
        switch error {
        case .permissionDenied:
            phase = .permissionDenied
        case .alreadyRecording:
            phase = .error(VoiceFlowError(
                title: "Gravação em andamento",
                message: "Finalize ou cancele a gravação atual antes de iniciar outra.",
                primaryAction: .recordAgain,
                canRetryPendingAudio: false
            ))
        case .notRecording:
            phase = .idle
        case .encodingFailed:
            phase = .error(Self.unexpectedRecorderError())
        case .emptyRecording:
            phase = .error(VoiceFlowError(
                title: "Nenhum som capturado",
                message: "O áudio ficou vazio. Tente falar mais perto do microfone.",
                primaryAction: .recordAgain,
                canRetryPendingAudio: false
            ))
        }
    }

    private func handleAPIError(_ error: VoiceAPIError) {
        if case .notAnEntry(let transcript) = error {
            pendingAudioData = nil
            phase = .notAnEntry(transcript: transcript)
            return
        }

        if let issue = VoiceFlowError.from(error, hasPendingAudio: hasPendingAudio) {
            if !issue.canRetryPendingAudio {
                pendingAudioData = nil
            }
            phase = .error(issue)
        }
    }

    private static func unexpectedRecorderError() -> VoiceFlowError {
        VoiceFlowError(
            title: "Erro ao gravar áudio",
            message: "Não foi possível acessar o microfone neste momento. Tente novamente.",
            primaryAction: .recordAgain,
            canRetryPendingAudio: false
        )
    }
}

// MARK: - SwiftUI View

struct VoiceEntryView: View {
    @State private var flow: VoiceEntryFlow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(flow: VoiceEntryFlow? = nil) {
        _flow = State(initialValue: flow ?? VoiceEntryFlow())
    }

    var body: some View {
        NavigationStack {
            Group {
                switch flow.phase {
                case .idle:
                    idleView
                case .permissionDenied:
                    permissionDeniedView
                case .recording:
                    recordingView
                case .sending:
                    sendingView
                case .notAnEntry(let transcript):
                    notAnEntryView(transcript: transcript)
                case .review(let draft):
                    VoiceReviewForm(flow: flow, draft: draft)
                case .error(let issue):
                    errorView(issue: issue)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.25), value: phaseKey)
            .background(Theme.background)
            .navigationTitle("Por voz")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") {
                        flow.cleanupOnDismiss()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        flow.openCredentialsSheet()
                    } label: {
                        Label("Configurar API", systemImage: "gearshape")
                    }
                    .accessibilityLabel("Configurar API")
                }
            }
            .sheet(isPresented: $flow.isShowingCredentialsSheet) {
                VoiceAPICredentialsSheet(flow: flow)
            }
            .onChange(of: flow.didSave) { _, saved in
                if saved {
                    dismiss()
                }
            }
            .onDisappear {
                flow.cleanupOnDismiss()
            }
            .task {
                if let account = flow.account, account.state == nil { await account.refresh() }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var phaseKey: String {
        switch flow.phase {
        case .idle: "idle"
        case .permissionDenied: "denied"
        case .recording: "recording"
        case .sending: "sending"
        case .notAnEntry: "notAnEntry"
        case .review: "review"
        case .error: "error"
        }
    }

    // MARK: - Idle

    private var idleView: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 20)

                ZStack {
                    Circle()
                        .strokeBorder(Theme.blue.opacity(0.28), lineWidth: 1.5)
                        .frame(width: 120, height: 120)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .glassEffect(.regular.tint(Theme.blue), in: .circle)
                }
                .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text("Fale seu lançamento")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Descreva gasto ou receita com valor em até 15 segundos. Você revisa tudo antes de salvar.")
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("EXEMPLOS")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                    exampleRow("“Gastei 45 reais na padaria hoje”")
                    exampleRow("“Recebi 1.200 reais de projeto ontem”")
                }
                .card(radius: 20, padding: 16)

                if flow.configuredBaseURL == nil {
                    UnavailableNote(text: "Configure a URL e o token no ícone de engrenagem antes do primeiro envio.")
                }

                Button("Gravar") {
                    Task { await flow.startRecording() }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .padding(16)
        }
    }

    private func exampleRow(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(hex: 0x64B5FF))
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white)
        }
    }

    // MARK: - Permission Denied

    private var permissionDeniedView: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 32)
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Theme.redText)
                    .frame(width: 80, height: 80)
                    .background(Theme.card, in: .circle)
                    .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text("Microfone bloqueado")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("O Finup precisa de permissão de microfone para gravar lançamentos por voz. Libere o acesso nos Ajustes do iOS.")
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    Button("Abrir Ajustes") {
                        if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                            openURL(settingsURL)
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Button("Preencher manualmente") {
                        flow.startManualEntry(fromTranscript: "")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(16)
        }
    }

    // MARK: - Recording

    private var recordingView: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 24)

                RecordingIndicator(reduceMotion: reduceMotion)

                VStack(spacing: 10) {
                    Text("Ouvindo...")
                        .font(.headline)
                        .foregroundStyle(Theme.redText)
                        .accessibilityAddTraits(.isHeader)

                    Text(flow.formattedElapsedTime)
                        .font(.system(size: 34, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .accessibilityLabel("Tempo gravado: \(Int(flow.elapsedSeconds)) de 15 segundos")

                    ProgressView(value: flow.recordingProgress)
                        .tint(Theme.red)
                        .frame(maxWidth: 220)
                }

                VStack(spacing: 12) {
                    Button("Concluir") {
                        Task { await flow.finishRecording() }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(flow.isStoppingRecording)

                    Button("Cancelar") {
                        flow.cancelRecording()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(flow.isStoppingRecording)
                }
            }
            .padding(16)
        }
    }

    // MARK: - Sending

    private var sendingView: some View {
        VStack(spacing: 24) {
            Spacer()
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            VStack(spacing: 8) {
                Text("Interpretando áudio...")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("Transcrevendo sua fala e extraindo valor, descrição e data.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button("Cancelar") {
                flow.cancelSending()
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(16)
    }

    // MARK: - 422 Not An Entry

    private func notAnEntryView(transcript: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HeardTranscriptCard(
                    transcript: transcript,
                    emptyFallback: "Nenhuma fala foi reconhecida no áudio enviado."
                )

                VStack(alignment: .leading, spacing: 8) {
                    Label("Não foi possível montar o lançamento", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.orange)
                    Text("Não conseguimos identificar um valor ou tipo (gasto/receita) nessa fala. Você pode gravar novamente ou preencher manualmente aproveitando o texto.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                .card(radius: 20, padding: 16)

                VStack(spacing: 12) {
                    Button("Gravar novamente") {
                        flow.resetToIdle()
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Button("Preencher manualmente") {
                        flow.startManualEntry(fromTranscript: transcript)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(16)
        }
    }

    // MARK: - Error

    private func errorView(issue: VoiceFlowError) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 28)

                Image(systemName: issue.primaryAction == .configureAPI ? "key.slash.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Theme.orange)
                    .frame(width: 80, height: 80)
                    .background(Theme.card, in: .circle)
                    .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text(issue.title)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text(issue.message)
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }

                errorActions(issue: issue)
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func errorActions(issue: VoiceFlowError) -> some View {
        VStack(spacing: 12) {
            switch issue.primaryAction {
            case .configureAPI:
                Button("Configurar API") { flow.openCredentialsSheet() }
                    .buttonStyle(PrimaryButtonStyle())
            case .retryPendingAudio:
                Button("Reenviar gravação") { Task { await flow.retryPendingAudio() } }
                    .buttonStyle(PrimaryButtonStyle())
            case .recordAgain:
                Button("Gravar novamente") { flow.resetToIdle() }
                    .buttonStyle(PrimaryButtonStyle())
            }

            if issue.canRetryPendingAudio && issue.primaryAction != .retryPendingAudio {
                Button("Reenviar gravação") { Task { await flow.retryPendingAudio() } }
                    .buttonStyle(SecondaryButtonStyle())
            }

            if issue.primaryAction != .recordAgain {
                Button("Gravar novamente") { flow.resetToIdle() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}

// MARK: - Subviews

private struct VoiceReviewForm: View {
    @Bindable var flow: VoiceEntryFlow
    let draft: VoiceEntryDraft

    private var kindBinding: Binding<VoiceEntryKind> {
        Binding(
            get: { flow.reviewDraft?.kind ?? draft.kind },
            set: { flow.updateDraftKind($0) }
        )
    }

    private var amountBinding: Binding<String> {
        Binding(
            get: { flow.amountText },
            set: { flow.updateAmountText($0) }
        )
    }

    private var descriptionBinding: Binding<String> {
        Binding(
            get: { flow.reviewDraft?.description ?? draft.description },
            set: { flow.updateDescription($0) }
        )
    }

    private var dateBinding: Binding<Date> {
        Binding(
            get: { VoiceEntryFlow.localPickerDate(fromUTCMidnight: flow.reviewDraft?.date ?? draft.date) },
            set: { flow.updateLocalDate($0) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !draft.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HeardTranscriptCard(transcript: draft.transcript)
                }

                Picker("Tipo", selection: kindBinding) {
                    Text("Gasto").tag(VoiceEntryKind.expense)
                    Text("Receita").tag(VoiceEntryKind.income)
                }
                .pickerStyle(.segmented)

                amountCard
                descriptionCard
                dateCard
                if let account = flow.account {
                    accountCard(account)
                }

                if let saveError = flow.saveErrorMessage {
                    if let account = flow.account {
                        AccountErrorNote(account: account, message: saveError, isExpired: flow.isSaveSessionExpired)
                            .card(radius: 16, padding: 14)
                    } else {
                        Text(saveError)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.redText)
                            .card(radius: 16, padding: 14)
                    }
                }

                actionButtons
            }
            .padding(16)
        }
    }

    private var amountCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Valor")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("R$")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                TextField("0,00", text: amountBinding)
                    .font(.system(size: 36, weight: .bold).monospacedDigit())
                    .foregroundStyle(kindBinding.wrappedValue == .income ? Theme.green : .white)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Valor em reais")
            }
            if !flow.amountText.isEmpty && !flow.isAmountValid {
                Text("Informe um valor positivo menor que R$ 10.000.000,00.")
                    .font(.footnote)
                    .foregroundStyle(Theme.redText)
            }
        }
        .card(radius: 20, padding: 16)
    }

    private var descriptionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Descrição")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Text("\(draft.trimmedDescription.count)/\(VoiceRecordingLimits.maxDescriptionLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(
                        draft.trimmedDescription.count > VoiceRecordingLimits.maxDescriptionLength
                            ? Theme.redText
                            : Theme.secondary
                    )
            }
            TextField("Ex.: Padaria, Uber, Salário", text: descriptionBinding)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(Theme.raised, in: .rect(cornerRadius: 12))
                .accessibilityLabel("Descrição do lançamento")
            if let error = flow.descriptionValidationError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Theme.redText)
            }
        }
        .card(radius: 20, padding: 16)
    }

    private var dateCard: some View {
        VStack(spacing: 0) {
            DatePicker("Data", selection: dateBinding, displayedComponents: .date)
                .frame(minHeight: 48)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Theme.card, in: .rect(cornerRadius: 20))
    }

    @ViewBuilder private func accountCard(_ account: Account) -> some View {
        if flow.isAccountUnavailable {
            UnavailableNote(text: AccountStatusView.unreadable)
                .card(radius: 20, padding: 16)
        } else {
            VStack(spacing: 0) {
                AdaptiveRow(spacing: 4) {
                    Text("Banco").frame(maxWidth: .infinity, alignment: .leading)
                    AccountBankPicker(account: account, selection: Binding(
                        get: { flow.selectedBankID }, set: { flow.updateDraftBank($0) }))
                        .labelsHidden()
                        .frame(minHeight: 44)
                }
                .frame(minHeight: 48)
                Theme.separator.frame(height: 1)
                AdaptiveRow(spacing: 4) {
                    Text("Categoria").frame(maxWidth: .infinity, alignment: .leading)
                    Picker("Categoria", selection: Binding(
                        get: { flow.selectedCategoryID }, set: { flow.updateDraftCategory($0) })) {
                        ForEach(flow.categories) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(minHeight: 44)
                }
                .frame(minHeight: 48)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .background(Theme.card, in: .rect(cornerRadius: 20))
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button(kindBinding.wrappedValue == .income ? "Salvar receita" : "Salvar gasto") {
                Task { await flow.saveDraft() }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!flow.canSaveDraft)

            Button("Gravar novamente") {
                flow.resetToIdle()
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(flow.isSaving)
        }
    }
}

// MARK: - Subviews

private struct HeardTranscriptCard: View {
    let transcript: String
    var emptyFallback: String?

    var body: some View {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "quote.bubble.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(hex: 0x64B5FF))
                    .accessibilityHidden(true)
                Text("O que foi ouvido")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
            }
            if trimmed.isEmpty {
                Text(emptyFallback ?? "Nenhuma fala reconhecida.")
                    .font(.body)
                    .foregroundStyle(Theme.secondary)
            } else {
                Text(transcript)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(radius: 20, padding: 16)
        .accessibilityElement(children: .combine)
    }
}

private struct RecordingIndicator: View {
    let reduceMotion: Bool
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.red.opacity(0.18))
                .frame(width: 128, height: 128)
                .scaleEffect(pulsing && !reduceMotion ? 1.15 : 1.0)
                .opacity(pulsing && !reduceMotion ? 0.55 : 0.9)

            Image(systemName: "waveform")
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .glassEffect(.regular.tint(Theme.red), in: .circle)
        }
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
    }
}

private struct VoiceAPICredentialsSheet: View {
    @Bindable var flow: VoiceEntryFlow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("As credenciais são armazenadas apenas no Keychain do aparelho.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)

                    if flow.hasPendingAudio {
                        UnavailableNote(text: "Você tem uma gravação aguardando envio. Ao salvar, ela será reenviada automaticamente.")
                            .card(radius: 16, padding: 14)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("URL da API (HTTPS)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                        TextField("https://finup-api.seudominio.com", text: $flow.credentialsBaseURLInput)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.URL)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .background(Theme.raised, in: .rect(cornerRadius: 12))
                            .accessibilityLabel("URL da API")
                    }
                    .card(radius: 20, padding: 16)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Bearer Token")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                        SecureField("Cole seu token de acesso", text: $flow.credentialsTokenInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .background(Theme.raised, in: .rect(cornerRadius: 12))
                            .accessibilityLabel("Bearer Token")
                    }
                    .card(radius: 20, padding: 16)

                    if let error = flow.credentialsFormError {
                        Text(error)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.redText)
                    }

                    VStack(spacing: 12) {
                        Button("Salvar") {
                            Task {
                                await flow.saveCredentials(
                                    baseURLString: flow.credentialsBaseURLInput,
                                    token: flow.credentialsTokenInput
                                )
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())

                        Button("Limpar") {
                            flow.clearCredentials()
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle("Configurar API")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") {
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
