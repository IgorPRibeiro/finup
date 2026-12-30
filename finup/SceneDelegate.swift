//
//  SceneDelegate.swift
//  finup
//
//  Created by Igor Pinheiro Ribeiro on 22/06/25.
//

import UIKit
import SwiftUI

class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?
    /// Hides balances in the app switcher snapshot.
    private var privacyCover: UIWindow?


    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let persistence = PersistenceController.shared
        let store = FinanceStore(context: persistence.container.viewContext, account: .shared)
        let host = UIHostingController(rootView: RootView(store: store, onImport: {}))
        // The coordinator presents the picker and the import sheet from the
        // root; the closure keeps it alive and it only holds `host` weakly.
        let importer = StatementImportCoordinator(presenter: host, container: persistence.container, account: .shared)
        host.rootView = RootView(store: store, onImport: { importer.start() })

        let window = UIWindow(windowScene: windowScene)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        // Called as the scene is being released by the system.
        // This occurs shortly after the scene enters the background, or when its session is discarded.
        // Release any resources associated with this scene that can be re-created the next time the scene connects.
        // The scene may re-connect later, as its session was not necessarily discarded (see `application:didDiscardSceneSessions` instead).
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        // Called when the scene has moved from an inactive state to an active state.
        // Use this method to restart any tasks that were paused (or not yet started) when the scene was inactive.
        privacyCover?.isHidden = true
        privacyCover = nil
    }

    func sceneWillResignActive(_ scene: UIScene) {
        // Called when the scene will move from an active state to an inactive state.
        // This may occur due to temporary interruptions (ex. an incoming phone call).
        // A window of its own, above alerts and sheets presented while inactive.
        guard let windowScene = scene as? UIWindowScene, privacyCover == nil else { return }
        let cover = UIWindow(windowScene: windowScene)
        cover.windowLevel = .alert + 1
        cover.overrideUserInterfaceStyle = .dark
        let screen = UIViewController()
        screen.view.backgroundColor = .black
        screen.view.accessibilityViewIsModal = true
        let title = UILabel()
        title.text = "Finup"
        title.font = .preferredFont(forTextStyle: .largeTitle)
        title.textColor = .secondaryLabel
        title.translatesAutoresizingMaskIntoConstraints = false
        screen.view.addSubview(title)
        NSLayoutConstraint.activate([
            title.centerXAnchor.constraint(equalTo: screen.view.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: screen.view.centerYAnchor),
        ])
        cover.rootViewController = screen
        cover.isHidden = false
        privacyCover = cover
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Called as the scene transitions from the background to the foreground.
        // Use this method to undo the changes made on entering the background.
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        // Called as the scene transitions from the foreground to the background.
        // Use this method to save data, release shared resources, and store enough scene-specific state information
        // to restore the scene back to its current state.

        // Save changes in the application's managed object context when the application transitions to the background.
        (UIApplication.shared.delegate as? AppDelegate)?.saveContext()
    }


}

