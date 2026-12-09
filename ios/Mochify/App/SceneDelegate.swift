import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var container: AppContainer?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let container: AppContainer
        do {
            container = try AppContainer()
        } catch {
            fatalError("Failed to initialize Mochify database: \(error)")
        }
        self.container = container

        let tabBarController = UITabBarController()

        let reviewTab = UITab(
            title: "Review",
            image: UIImage(systemName: "rectangle.stack.fill"),
            identifier: "review"
        ) { _ in
            let study = StudyViewController(container: container, mode: .today(deckId: nil, title: "Review"))
            return UINavigationController(rootViewController: study)
        }

        let decksTab = UITab(
            title: "Decks",
            image: UIImage(systemName: "books.vertical.fill"),
            identifier: "decks"
        ) { _ in
            let nav = UINavigationController(rootViewController: DeckListViewController(container: container))
            nav.navigationBar.prefersLargeTitles = true
            return nav
        }

        let browseTab = UISearchTab { _ in
            let browse = CardBrowseViewController(container: container, deckId: nil, deckName: "Browse")
            let nav = UINavigationController(rootViewController: browse)
            nav.navigationBar.prefersLargeTitles = true
            return nav
        }

        tabBarController.tabs = [reviewTab, decksTab, browseTab]

        let window = UIWindow(windowScene: windowScene)
        window.tintColor = Theme.accent
        window.rootViewController = tabBarController
        window.makeKeyAndVisible()
        self.window = window

        triggerSync()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        triggerSync()
    }

    private func triggerSync() {
        guard let container, container.settings.isConfigured else { return }
        Task {
            if let summary = try? await container.syncEngine.sync(), summary.hasChanges {
                await MainActor.run {
                    NotificationCenter.default.post(name: .mochifyDataDidChange, object: nil)
                }
            }
        }
    }
}

extension Notification.Name {
    static let mochifyDataDidChange = Notification.Name("mochify.dataDidChange")
}
