//
//  AppDelegate.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 22/06/25.
//

import UIKit
import CoreData

@main
class AppDelegate: UIResponder, UIApplicationDelegate {



    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        StatementImportCoordinator.removeLeftoverCopies()
        AVVoiceAudioRecorder.removeStaleRecordings()
        #if DEBUG
        Task { await DemoData.seedIfRequested(into: PersistenceController.shared) }
        #endif
        // A protected store cannot open before the first unlock (e.g. prewarm): retry once data is available.
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
            let persistence = PersistenceController.shared
            guard persistence.loadError != nil else { return }
            persistence.loadStores()
            if persistence.loadError == nil {
                NotificationCenter.default.post(name: .init("StatementImported"), object: nil)
            }
        }
        return true
    }

    // MARK: UISceneSession Lifecycle

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Called when a new scene session is being created.
        // Use this method to select a configuration to create the new scene with.
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        // Called when the user discards a scene session.
        // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
        // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
    }

    // MARK: - Core Data stack

    /// Delegates to `PersistenceController` so the same Core Data stack
    /// configuration is shared with unit tests (via an in-memory store).
    var persistentContainer: NSPersistentContainer {
        PersistenceController.shared.container
    }

    // MARK: - Core Data Saving support

    func saveContext () {
        PersistenceController.shared.saveContext()
    }

}

