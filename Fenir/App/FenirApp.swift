import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_: UIApplication, willFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Look.letterSystemParts()
        return true
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let session = Session(way: Reach.way)
    /// Someone looks around in the example.
    private var isInExample = false
    private var gate: Gate?

    func scene(_ scene: UIScene, willConnectTo _: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = Brightness.saved.style
        // The tests of how it feels use the example, as it is.
        if CommandLine.arguments.contains("-example") {
            window.rootViewController = RootController(model: AppModel(household: MadeUp.household(now: .now)))
        } else {
            session.changed = { [weak self] in
                self?.isInExample = false
                self?.show()
            }
            session.moved = Reach.moved
            session.learned = { Reach.learn($0, of: $1) }
            session.lastSaid = { $0.link.flatMap(Reach.learned) }
            session.toldMore = { [weak self] in self?.gate?.tell($0) }
            session.open()
            show()
        }
        window.makeKeyAndVisible()
        if AwayTrial.isUsed { Task { await AwayTrial.shared.opened() } }
    }

    private func show() {
        guard let window else { return }
        gate?.end()
        gate = nil
        let page: UIViewController
        var opens: ((String) -> Void)?
        if let feed = session.feed {
            let model = AppModel(household: feed.household)
            page = RootController(model: model)
            opens = { [weak model] in model?.openTapped($0) }
        } else if isInExample {
            let household = MadeUp.household(now: .now)
            household.signOut = { [weak self] in
                self?.isInExample = false
                self?.show()
            }
            page = RootController(model: AppModel(household: household))
        } else {
            let saved = UserDefaults.standard, place = "where" // the address says nothing of who was here
            let gate = Gate(told: session.told, before: saved.string(forKey: place), device: UIDevice.current.name, way: Reach.keyed, around: Browse.around, remember: { saved.set($0, forKey: place) }, lookAround: { [weak self] in
                self?.isInExample = true
                self?.show()
            }, done: { [session] in try await session.signedIn($0, server: $1, secret: $2, isWanted: $3) })
            self.gate = gate
            page = GateController(gate: gate)
        }
        window.rootViewController?.presentedViewController?.dismiss(animated: false)
        Pictures.forget()
        window.rootViewController = page
        page.loadViewIfNeeded()
        Notices.shared.tapped.opens = opens
        if window.isKeyWindow, !Motion.isCalm { UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {} }
    }

    func sceneWillEnterForeground(_: UIScene) {
        Reach.moved()
        session.feed?.live.nudge()
        session.learn()
    }

    func sceneDidBecomeActive(_: UIScene) { session.feed?.isInFront = true }
    func sceneWillResignActive(_: UIScene) { session.feed?.isInFront = false }

    /// iOS can end the app there without a word.
    func sceneDidEnterBackground(_: UIScene) { session.feed?.live.saveAndWait() }
}
