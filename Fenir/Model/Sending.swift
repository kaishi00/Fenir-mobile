import Foundation

/// What a message does that someone sends while their bot is still working.
enum Sending: String, CaseIterable, Sendable {
    case steer, interrupt, queue

    var name: LocalizedStringResource {
        switch self {
        case .steer: .steer
        case .interrupt: .interrupt
        case .queue: .queue
        }
    }
    var does: LocalizedStringResource {
        switch self {
        case .steer: "Read at the next step. Nothing stops."
        case .interrupt: "Stops the answer now and answers this."
        case .queue: "Waits until the answer is done."
        }
    }

    /// What Send does for a person on this phone. Each has their own, and nobody sees another's.
    static func usual(of person: String, in saved: UserDefaults = .standard) -> Sending {
        (saved.dictionary(forKey: file)?[person] as? String).flatMap(Sending.init) ?? .steer
    }
    func keep(for person: String, in saved: UserDefaults = .standard) {
        var all = saved.dictionary(forKey: Self.file) ?? [:]
        all[person] = rawValue
        saved.set(all, forKey: Self.file)
    }
    private static let file = "ways"
}

/// A message that Fenir has, and that isn't in its chat yet.
struct InQueue: Equatable, Sendable {
    /// What the person can have done with it.
    enum Act: Equatable, Sendable { case go(Sending), send, edit, remove }

    /// It goes in at the next step, once its files are there. Otherwise it waits until the bot is done.
    var steers = false
    /// The bot stopped before it. It goes only when the person says so.
    var isHeld = false
    /// The ways that it can go instead.
    var ways: [Sending] = []
    var canEdit = true
    /// None of its files came, and it has no words. It can only go away.
    var isEmpty = false
    /// What the person just asked for, until it is done.
    var doing: Act?
    var problem: String?

    func words(_ bot: String) -> String {
        switch doing {
        case .go(.steer): String(localized: "Going in at the next step")
        case .go(.interrupt): String(localized: "Ending the answer for it")
        case .go(.queue), .send: String(localized: .sending)
        case .edit: String(localized: "Getting it back")
        case .remove: String(localized: "Removing it")
        case nil where isEmpty: String(localized: "Its files didn’t arrive, so there is nothing to send.")
        case nil where isHeld: String(localized: "\(bot) didn’t get to this. It goes when you send it.")
        case nil where steers: String(localized: "Waits for its files, while \(bot) goes on")
        case nil: String(localized: "Waits until \(bot) is done")
        }
    }
}
