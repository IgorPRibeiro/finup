import Foundation

enum VoiceBatchConstants {
    static let batchID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    static let bankName = "Voz"
}

enum VoiceRecordingLimits {
    static let maxDurationSeconds: TimeInterval = 15.0
    static let sampleRate: Double = 16_000
    static let channels: Int = 1
    static let bitRate: Int = 32_000
    static let maxUploadBytes: Int = 1_000_000
    static let maxDescriptionLength: Int = 140
}

enum VoiceEntryKind: String, Codable, CaseIterable, Sendable {
    case expense
    case income
}

struct VoiceEntryDraft: Equatable, Identifiable, Sendable {
    let id: UUID
    var kind: VoiceEntryKind
    /// Valor positivo em BRL (ex.: 45.90). O sinal é aplicado em `signedAmount`.
    var amount: Decimal
    var description: String
    /// Dia civil em meia-noite UTC (`SpendingSummary.calendar`).
    var date: Date
    let transcript: String
    /// Account only; `nil` = the form's default (main bank, suggested category).
    var bankID: String?
    var categoryID: String?

    init(
        id: UUID = UUID(),
        kind: VoiceEntryKind,
        amount: Decimal,
        description: String,
        date: Date,
        transcript: String
    ) {
        self.id = id
        self.kind = kind
        self.amount = amount
        self.description = description
        self.date = date
        self.transcript = transcript
    }

    var signedAmount: Decimal { kind == .expense ? -abs(amount) : abs(amount) }
    var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isValid: Bool {
        !amount.isNaN
            && amount > 0
            && amount < Decimal(10_000_000)
            && !trimmedDescription.isEmpty
            && trimmedDescription.count <= VoiceRecordingLimits.maxDescriptionLength
            && !trimmedDescription.contains("|")
    }
}

struct VoiceInterpretResult: Equatable, Sendable {
    let transcript: String
    let draft: VoiceEntryDraft
}

enum VoiceAPIError: Error, Equatable, Sendable {
    case missingConfiguration
    case insecureEndpoint
    case unauthorized
    case audioTooLarge
    case unsupportedMediaType
    case invalidAudio
    case audioTooLong(seconds: Double?, max: Int)
    case notAnEntry(transcript: String)
    case serverUnavailable
    case networkFailure
}
