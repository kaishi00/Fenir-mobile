import Foundation

/// The chat of a notification that was tapped. The tap can come before the app shows anything, so it waits until it can.
@MainActor final class Tapped {
    /// What opens a chat. Nil while nobody is signed in, or in the example.
    var opens: ((String) -> Void)? { didSet { go() } }
    private var waiting: String?

    /// `device`: whoever is signed in here now. A notification of someone who was here before opens nothing.
    func tap(_ notice: Notice.Info?, device: String?) {
        guard let notice, let chat = notice.chat, let device, notice.device == device else { return }
        waiting = chat
        go()
    }
    func forget() { waiting = nil }

    private func go() {
        guard let opens, let chat = waiting else { return }
        waiting = nil
        opens(chat)
    }
}
