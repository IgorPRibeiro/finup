//
//  PersistenceController.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import CoreData
import os

/// Owns the Core Data stack. A single shared instance backs the running app;
/// an in-memory instance is used by tests so they never touch the real store.
///
/// Loading never crashes and never deletes the store: on failure (for
/// example a protected store opened before the first unlock) `loadError` is
/// set and the UI offers `loadStores()` again.
final class PersistenceController {
    static let shared = PersistenceController()

    private static let logger = Logger(subsystem: "com.igorpr.finup", category: "Persistence")

    private static let model: NSManagedObjectModel = {
        guard let url = Bundle.main.url(forResource: "finup", withExtension: "momd"),
              let model = NSManagedObjectModel(contentsOf: url) else {
            preconditionFailure("finup.momd ausente ou inválido no bundle do app.")
        }
        return model
    }()

    let container: NSPersistentContainer
    /// Last error from `loadStores()`; `nil` once the store is open.
    private(set) var loadError: Error?

    init(inMemory: Bool = false, storeURL: URL? = nil) {
        container = NSPersistentContainer(name: "finup", managedObjectModel: Self.model)

        if inMemory {
            let description = NSPersistentStoreDescription()
            description.url = URL(fileURLWithPath: "/dev/null")
            container.persistentStoreDescriptions = [description]
        } else {
            if let storeURL {
                container.persistentStoreDescriptions.first?.url = storeURL
            }
            for description in container.persistentStoreDescriptions {
                description.setOption(FileProtectionType.complete as NSObject, forKey: NSPersistentStoreFileProtectionKey)
            }
        }
        container.viewContext.mergePolicy = NSMergePolicy.error
        loadStores()
    }

    /// Opens the stores that are not open yet. Safe to call again to retry.
    func loadStores() {
        guard container.persistentStoreCoordinator.persistentStores.isEmpty else { return }
        loadError = nil
        container.loadPersistentStores { description, error in
            if let error {
                self.loadError = error
                Self.logger.error("Falha ao abrir o store: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            } else if let url = description.url, url.path != "/dev/null" {
                Self.protect(storeAt: url)
            }
        }
    }

    /// Re-applied on every launch: the folder stays out of iCloud/device
    /// backups, and store files created before file protection existed get it.
    private static func protect(storeAt url: URL) {
        var folder = url.deletingLastPathComponent()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try folder.setResourceValues(values)
        } catch {
            logger.error("Não foi possível excluir o store do backup: \((error as NSError).code, privacy: .public)")
        }
        for suffix in ["", "-wal", "-shm"] {
            let path = url.path + suffix
            guard FileManager.default.fileExists(atPath: path) else { continue }
            do {
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: path)
            } catch {
                logger.error("Não foi possível proteger \(suffix.isEmpty ? "o store" : suffix, privacy: .public): \((error as NSError).code, privacy: .public)")
            }
        }
    }

    /// Saves pending edits of the view context. On failure the edits are
    /// rolled back (never a crash) and the error is returned to the caller.
    @discardableResult
    func saveContext() -> Error? {
        let context = container.viewContext
        guard context.hasChanges else { return nil }
        do {
            try context.save()
            return nil
        } catch {
            context.rollback()
            let nsError = error as NSError
            Self.logger.error("Falha ao salvar: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")
            return error
        }
    }
}
