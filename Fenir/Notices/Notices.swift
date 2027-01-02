import CryptoKit
import UIKit
import UserNotifications

/// Notifications on this phone, for whoever is signed in. Nothing here reads what is on screen.
@MainActor @Observable
final class Notices: NSObject {
    static let shared = Notices()
    enum State: Equatable { case off, notAllowed, noRelay, on, failed }

    private(set) var state = State.off
    /// A tap on a notification leads to its chat.
    @ObservationIgnored let tapped = Tapped()
    /// For this phone's address. The answer comes to the app delegate.
    @ObservationIgnored var askApple: () -> Void = { UIApplication.shared.registerForRemoteNotifications() }
    /// Apple brings nothing here any more.
    @ObservationIgnored var leaveApple: () -> Void = { UIApplication.shared.unregisterForRemoteNotifications() }
    @ObservationIgnored private let saved = UserDefaults.standard
    @ObservationIgnored private var registering: Task<Void, Never>?
    @ObservationIgnored private lazy var answering = LockScreenAnswer(device: { Keychain.binding()?.device }) { notice in
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: Center.content(notice), trigger: nil))
    }

    /// Whether they show what was written.
    var preview: Bool {
        get { saved.object(forKey: "notices.preview") as? Bool ?? true }
        set { saved.set(newValue, forKey: "notices.preview"); register() }
    }
    /// Whether "Run once" on a locked phone asks to unlock it first. "Don't run" never does.
    var unlockFirst: Bool {
        get { saved.object(forKey: "notices.unlock-first") as? Bool ?? true }
        set { saved.set(newValue, forKey: "notices.unlock-first"); buttons() }
    }

    /// As the app starts, which can also be in the background, for a tap on a button.
    func start() {
        Wording.leave()
        UNUserNotificationCenter.current().delegate = self
        buttons()
        answering.interrupted()
        // Apple can give a phone another address at any time, and the server drops one that failed.
        register()
    }

    func signedIn(server: URL, secret: String) throws {
        try Keychain.save(PhoneBinding(server: server, secret: secret))
        clear()
        register() // the phone may have been allowed to tell the person before
    }

    /// First what opens notifications goes, then what they left. That goes even if the key can't be removed, which the
    /// caller has to tell the person. The server forgets the phone with its session.
    func signedOut() throws {
        defer { clear() }
        try Keychain.remove()
    }

    private func clear() {
        state = .off
        answering.forget()
        tapped.forget()
        Copied.forget()
        for name in ["notices.preview", "notices.unlock-first", "notices.off"] { saved.removeObject(forKey: name) }
        buttons()
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }

    /// Asks the person, the first time.
    func turnOn() async {
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        if allowed {
            saved.removeObject(forKey: "notices.off")
            register()
        } else { state = .notAllowed }
    }

    /// Nothing comes from now on, also if the server can't be told.
    func turnOff() async {
        saved.set(true, forKey: "notices.off")
        leaveApple()
        state = .off
        await registering?.value
        if isOff, let binding = Keychain.binding() { try? await HomeServer(binding: binding).forgetHere() }
        if isOff { state = .off }
    }
    /// The person turned them off in the app. What the phone allows is something else.
    private var isOff: Bool { saved.bool(forKey: "notices.off") }

    private func register() { if Keychain.binding() != nil, !isOff { askApple() } }

    /// One after the other, so that the last one to reach the server has what the person chose last.
    func got(token: Data) async {
        let before = registering, mine = Task { await before?.value; await tellServer(token) }
        registering = mine
        await mine.value
    }

    private func tellServer(_ token: Data) async {
        guard !isOff, let binding = Keychain.binding(), let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: binding.key) else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        let result: State
        do {
            let told = try await HomeServer(binding: binding).tellHere(token: token, publicKey: key.publicKey.x963Representation, preview: preview)
            result = told ? .on : .noRelay
        } catch { result = .failed }
        if Keychain.binding()?.device == binding.device, !isOff { state = result }
    }

    func gotNoToken() { if Keychain.binding() != nil, !isOff { state = .failed } }

    /// One that nobody sees, which takes others away.
    func quietly(_ payload: String?) async {
        if case .takeAway(let names) = Arrival.of(payload, binding: Keychain.binding(), standing: await Center.standing()) { Center.takeAway(names) }
    }

    private func buttons() { UNUserNotificationCenter.current().setNotificationCategories([question]) }
    var question: UNNotificationCategory {
        let once = UNNotificationAction(identifier: "once", title: String(localized: "Run once"), options: unlockFirst ? [.authenticationRequired] : [])
        let no = UNNotificationAction(identifier: "declined", title: String(localized: "Don’t run"), options: [])
        return UNNotificationCategory(identifier: Center.question, actions: [once, no], intentIdentifiers: [])
    }

    fileprivate func answered(_ said: String, _ notice: Notice) async {
        await answering.send(said, to: notice, home: Keychain.binding().map { HomeServer(binding: $0) })
    }
}

extension Notices: UNUserNotificationCenterDelegate {
    /// iOS keeps the app running until `done` is called, which it wants on the main thread.
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let request = response.notification.request, said = response.actionIdentifier
        let notice = ["once", "declined"].contains(said) ? Center.read(request.content, name: request.identifier) : nil
        let tap = said == UNNotificationDefaultActionIdentifier ? Center.info(request.content.userInfo) : nil
        nonisolated(unsafe) let done = done
        Task { @MainActor in
            if let tap { tapped.tap(tap, device: Keychain.binding()?.device) }
            if let notice { await answered(said, notice) }
            done()
        }
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification, withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void) {
        show([.banner, .list, .sound])
    }
}

extension AppDelegate {
    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Notices.shared.start()
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { await Notices.shared.got(token: token) }
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError _: any Error) { Notices.shared.gotNoToken() }

    func application(_: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        let payload = userInfo["p"] as? String
        Task {
            await Notices.shared.quietly(payload)
            done(.noData)
        }
    }
}
