import UserNotifications

/// What iOS shows, in Fenir's own words.
enum Center {
    /// The one kind that has buttons.
    static let question = "question"

    static func standing() async -> [Notice] {
        await withCheckedContinuation { go in
            UNUserNotificationCenter.current().getDeliveredNotifications { all in
                go.resume(returning: all.compactMap { read($0.request.content, name: $0.request.identifier) })
            }
        }
    }

    static func takeAway(_ names: [String]) {
        if !names.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: names) }
    }

    /// Nothing if it isn't one of ours, such as one that couldn't be opened.
    static func read(_ content: UNNotificationContent, name: String) -> Notice? {
        guard let info = info(content.userInfo) else { return nil }
        return Notice(name: name, title: content.title, subtitle: content.subtitle, body: content.body, info: info)
    }

    static func info(_ userInfo: [AnyHashable: Any]) -> Notice.Info? {
        guard let data = userInfo["fenir"] as? Data else { return nil }
        return try? JSONDecoder().decode(Notice.Info.self, from: data)
    }

    /// As the relay gave it, in the app's language.
    static func unopened(_ content: UNNotificationContent, _ wording: Wording) -> UNNotificationContent {
        guard let own = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        own.body = wording.unopened
        return own
    }

    static func content(_ notice: Notice, silent: Bool = false) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = notice.subtitle
        content.body = notice.body
        content.threadIdentifier = notice.info.place ?? ""
        content.categoryIdentifier = notice.info.approval == nil ? "" : question
        content.sound = silent ? nil : .default
        if let data = try? JSONEncoder().encode(notice.info) { content.userInfo = ["fenir": data] }
        return content
    }
}
