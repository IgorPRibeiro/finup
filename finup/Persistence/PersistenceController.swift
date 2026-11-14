//
//  PersistenceController.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 31/10/26.
//

import CoreData

/// Owns the Core Data stack. A single shared instance backs the running app;
/// an in-memory instance is used by tests so they never touch the real store.
final class PersistenceController {
    static let shared = PersistenceController()

    private static let model: NSManagedObjectModel = {
        let url = Bundle.main.url(forResource: "finup", withExtension: "momd")!
        return NSManagedObjectModel(contentsOf: url)!
    }()

    let container: NSPersistentContainer

    init(inMemory: Bool = false, storeURL: URL? = nil) {
        container = NSPersistentContainer(name: "finup", managedObjectModel: Self.model)

        if inMemory {
            let description = NSPersistentStoreDescription()
            description.url = URL(fileURLWithPath: "/dev/null")
            container.persistentStoreDescriptions = [description]
        }

        if let storeURL, !inMemory {
            container.persistentStoreDescriptions.first?.url = storeURL
        }

        container.loadPersistentStores { _, error in
            if let error = error as NSError? {
                fatalError("Unresolved error \(error), \(error.userInfo)")
            }
        }
        container.viewContext.mergePolicy = NSMergePolicy.error
    }

    func saveContext() {
        let context = container.viewContext
        guard context.hasChanges else { return }
        do {
            try context.save()
        } catch {
            let nsError = error as NSError
            fatalError("Unresolved error \(nsError), \(nsError.userInfo)")
        }
    }
}
