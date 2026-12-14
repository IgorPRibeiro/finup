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
