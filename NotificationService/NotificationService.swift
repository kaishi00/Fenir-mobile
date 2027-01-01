import UserNotifications

/// iOS starts this for each notification before it shows it, also while the phone is locked and the app isn't running.
final class NotificationService: UNNotificationServiceExtension {
    private var finish: ((UNNotificationContent) -> Void)?
    private var given: UNNotificationContent?
    /// iOS says that time is up on another thread than the one that opens it.
    private let lock = NSLock()

    override func didReceive(_ request: UNNotificationRequest, withContentHandler finish: @escaping (UNNotificationContent) -> Void) {
        self.finish = finish
        let wording = Wording.ofTheApp
        given = Center.unopened(request.content, wording)
        let payload = request.content.userInfo["p"] as? String
        // iOS calls this once for each instance, and nothing else uses it while it waits here.
        nonisolated(unsafe) let me = self
        UNUserNotificationCenter.current().getDeliveredNotifications { all in
            let standing = all.compactMap { Center.read($0.request.content, name: $0.request.identifier) }
            switch Arrival.of(payload, binding: Keychain.binding(), standing: standing, wording: wording) {
            case .show(let notice, let old, let names):
                Center.takeAway(names)
                me.end(Center.content(notice, silent: old))
            case .takeAway(let names): // such a one has nothing to show, so iOS gives it to the app and not to this
                Center.takeAway(names)
                me.end(nil)
            case .unreadable:
                me.end(nil)
            }
        }
    }

    /// Too slow. It only says that there is something.
    override func serviceExtensionTimeWillExpire() { end(nil) }

    private func end(_ content: UNNotificationContent?) {
        let mine = lock.withLock { defer { finish = nil }; return finish }
        if let mine, let content = content ?? given { mine(content) }
    }
}
