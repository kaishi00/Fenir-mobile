import Foundation

/// An answer that the person gave on a notification, sent to their server by an app that may be in the background, on a
/// phone that may be locked. It is sent once and never again by itself, and the person hears of all but the usual end.
@MainActor struct LockScreenAnswer {
    /// Saved while an answer is on its way, so that it isn't forgotten if iOS ends the app then.
    struct Pending: Codable, Equatable { let info: Notice.Info; let bot: String }

    var saved: UserDefaults = .standard
    /// Which phone this is now. It changes while an answer is on its way if someone signs out.
    let device: () -> String?
    let say: (Notice) -> Void
    private let place = "notices.answering"

    init(saved: UserDefaults = .standard, device: @escaping () -> String?, say: @escaping (Notice) -> Void) {
        self.saved = saved
        self.device = device
        self.say = say
    }

    func send(_ said: String, to notice: Notice, home: HomeServer?) async {
        guard let approval = notice.info.approval else { return }
        // It was for whoever was signed in here before, so nothing of it is said again.
        guard let home, home.binding.device == notice.info.device else {
            let info = Notice.Info(device: "", id: UUID().uuidString)
            return say(Notice(title: "Fenir", body: String(localized: "Your answer wasn’t sent, because whoever was asked isn’t signed in here anymore."), info: info))
        }
        change { $0[approval] = Pending(info: notice.info, bot: notice.title) }
        defer { change { $0[approval] = nil } }
        do {
            let counts = try await home.answer(said, to: approval)
            if counts == "withdrawn" { tell(notice, String(localized: "The question was taken back before your answer came. Nothing was run because of it.")) }
            else if counts != said { tell(notice, String(localized: "This was answered before, so your answer changed nothing.")) }
        } catch HomeServer.Trouble.never {
            tell(notice, String(localized: "Not sent. Your Fenir couldn’t be reached. Open the chat to answer there."))
        } catch HomeServer.Trouble.refused {
            tell(notice, String(localized: "Not sent. Your Fenir didn’t take the answer. Open the chat to answer there."))
        } catch {
            tell(notice, String(localized: "Nobody knows whether your answer arrived. Open the chat to see."))
        }
    }

    /// At the app's next start.
    func interrupted() {
        let left = pending()
        forget()
        for was in left.values { tell(Notice(title: was.bot, body: "", info: was.info), String(localized: "Nobody knows whether your answer arrived. Open the chat to see.")) }
    }

    func forget() { saved.removeObject(forKey: place) }

    /// By question, since a second one can be answered while the first is on its way.
    private func pending() -> [String: Pending] {
        saved.data(forKey: place).flatMap { try? JSONDecoder().decode([String: Pending].self, from: $0) } ?? [:]
    }
    private func change(_ how: (inout [String: Pending]) -> Void) {
        var all = pending()
        how(&all)
        if all.isEmpty { forget() } else { saved.set(try? JSONEncoder().encode(all), forKey: place) }
    }

    /// Only to the person who answered. It has an ID of its own, so it stays when the question is taken away.
    private func tell(_ notice: Notice, _ words: String) {
        guard device() == notice.info.device else { return }
        let info = Notice.Info(device: notice.info.device, id: UUID().uuidString, chat: notice.info.chat, place: notice.info.place)
        say(Notice(title: notice.title, body: words, info: info))
    }
}
