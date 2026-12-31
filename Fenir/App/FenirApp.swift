import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        // Everything shown is made up until the app talks to a server. This is the only line that knows.
        let model = AppModel(household: MadeUp.household(now: .now))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = RootController(model: model)
        window.makeKeyAndVisible()
        self.window = window
        if AwayTrial.isUsed { Task { await AwayTrial.shared.opened() } }
    }
}
