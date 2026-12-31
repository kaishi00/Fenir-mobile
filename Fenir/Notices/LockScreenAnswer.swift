import Foundation

/// An answer that the person gave on a notification, sent to their server by an app that may be in the background, on a
/// phone that may be locked. It is sent once and never again by itself, and the person hears of all but the usual end.
@MainActor struct LockScreenAnswer {
    /// Saved while an answer is on its way, so that it isn't forgotten if iOS ends the app then.
    struct Pending: Codable, Equatable { let info: Notice.Info; let bot: String }

    var saved: UserDefaults = .standard
    let say: (Notice) -> Void
    private let place = "notices.answering"

    init(saved: UserDefaults = .standard, say: @escaping (Notice) -> Void) {
        self.saved = saved
        self.say = say
    }

    func send(_ said: String, to notice: Notice, household: HomeServer?) async {
        guard let approval = notice.info.approval else { return }
        // It was for whoever was signed in here before.
        guard let household, household.binding.device == notice.info.device else {
            return tell(notice, "Your answer wasn’t sent, because you’re signed out here.")
        }
        put(Pending(info: notice.info, bot: notice.title))
        defer { put(nil) }
        do {
            let counts = try await household.answer(said, to: approval)
            if counts == "withdrawn" { tell(notice, "The question was taken back before your answer came. Nothing was run because of it.") }
            else if counts != said { tell(notice, "This was answered before, so your answer changed nothing.") }
        } catch HomeServer.Trouble.never {
            tell(notice, "Not sent. Your Fenir couldn’t be reached. Open the chat to answer there.")
        } catch HomeServer.Trouble.refused {
            tell(notice, "Not sent. Your Fenir didn’t take the answer. Open the chat to answer there.")
        } catch {
            tell(notice, "Nobody knows whether your answer arrived. Open the chat to see.")
        }
    }

    /// At the app's next start.
    func interrupted(binding: PhoneBinding?) {
        guard let data = saved.data(forKey: place) else { return }
        put(nil)
        guard let was = try? JSONDecoder().decode(Pending.self, from: data), was.info.device == binding?.device else { return }
        tell(Notice(title: was.bot, body: "", info: was.info), "Nobody knows whether your answer arrived. Open the chat to see.")
    }

    func forget() { put(nil) }

    private func put(_ pending: Pending?) { saved.set(pending.flatMap { try? JSONEncoder().encode($0) }, forKey: place) }
    private func tell(_ notice: Notice, _ words: String) {
        var new = Notice(title: notice.title, body: words, info: notice.info)
        new.info.approval = nil
        say(new)
    }
}
