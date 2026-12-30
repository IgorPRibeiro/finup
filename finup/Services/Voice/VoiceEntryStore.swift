import CoreData
import Foundation

enum VoiceEntryStoreError: Error, Equatable, Sendable {
    case invalidDraft
    case storeUnavailable
}

protocol VoiceEntrySaving: Sendable {
    func save(_ draft: VoiceEntryDraft) async throws
}

final class CoreDataVoiceEntryStore: VoiceEntrySaving, @unchecked Sendable {
    private let container: NSPersistentContainer

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.container = container
    }

    func save(_ draft: VoiceEntryDraft) async throws {
        guard !container.persistentStoreCoordinator.persistentStores.isEmpty else {
            throw VoiceEntryStoreError.storeUnavailable
        }
        guard draft.isValid else {
            throw VoiceEntryStoreError.invalidDraft
        }

        let normalizedDate = SpendingSummary.calendar.startOfDay(for: draft.date)
        let externalID = draft.id.uuidString.lowercased()
        let dedupeKey = "voice:\(externalID)"
        let signedAmount = draft.signedAmount
        let trimmedDescription = draft.trimmedDescription
        let draftID = draft.id

        let writer = container.newBackgroundContext()
        writer.mergePolicy = NSMergePolicy.error
        try await writer.perform {
            let existingRequest = NSFetchRequest<ImportedTransaction>(entityName: "ImportedTransaction")
            existingRequest.predicate = NSPredicate(format: "dedupeKey == %@", dedupeKey)
            existingRequest.fetchLimit = 1
            if try writer.count(for: existingRequest) > 0 {
                return
            }

            let entity = ImportedTransaction(context: writer)
            entity.id = draftID
            entity.date = normalizedDate
            entity.amount = signedAmount as NSDecimalNumber
            entity.transactionDescription = trimmedDescription
            entity.bankName = VoiceBatchConstants.bankName
            entity.accountLabel = nil
            entity.currencyCode = "BRL"
            entity.externalIdentifier = externalID
            entity.dedupeKey = dedupeKey
            entity.importBatchID = VoiceBatchConstants.batchID
            entity.rawLine = nil
            entity.createdAt = Date()

            try writer.save()
        }
    }
}

/// Saves to the web account instead; the draft's id makes a retry replace, not duplicate.
struct AccountVoiceEntryStore: VoiceEntrySaving {
    let account: Account

    func save(_ draft: VoiceEntryDraft) async throws {
        guard draft.isValid, let bankID = draft.bankID, let categoryID = draft.categoryID else {
            throw VoiceEntryStoreError.invalidDraft
        }
        var value = draft.signedAmount * 100
        var cents = Decimal()
        NSDecimalRound(&cents, &value, 0, .plain)
        try await account.saveManualEntry(
            id: draft.id, date: draft.date, name: draft.trimmedDescription, categoryID: categoryID,
            bankID: bankID, cents: NSDecimalNumber(decimal: cents).intValue)
    }
}
