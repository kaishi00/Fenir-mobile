import Foundation

/// A bot's other chats: its tasks, and the sessions that the person began beside the Bot Chat.
struct Beside: Equatable, Identifiable, Sendable {
    enum State: Equatable, Sendable { case queued, running, waiting, needsYou, done, partly, failed, stopped }

    let id: String
    /// The chat of the bot it belongs to.
    var bot: String
    var title: String
    /// Of a task. Nil for a session.
    var state: State?
    /// What the person ought to know of that, as a sentence.
    var why: String?
    var goal: String?
    /// What it wrote last.
    var last: String = ""
    var used: Int?
    /// Nil: as many as it needs.
    var most: Int?
    var active: Date
    var activity = Activity.rests
    /// Work that isn't over. It can be stopped.
    var goesOn: Bool { state.map { [.queued, .running, .waiting, .needsYou].contains($0) } ?? false }
    var isTask: Bool { state != nil }
    /// What it waits for that the person can have it do without.
    var waitsFor: WaitsFor?
    enum WaitsFor: Equatable, Sendable { case others, answer, tokens }

    var inShort: String {
        switch state {
        case .queued: String(localized: "Waits for its turn")
        case .running: String(localized: .working)
        case .waiting: String(localized: .taskWaits)
        case .needsYou: String(localized: "Needs you")
        case .done: String(localized: .taskDone)
        case .partly: String(localized: "Partly done")
        case .failed: String(localized: "Didn’t get to the end")
        case .stopped: String(localized: .taskStopped)
        case nil: active.formatted(.relative(presentation: .named))
        }
    }
}

/// What the person can do with one.
enum BesideAct: Equatable, Sendable { case stop, goWithout, allowMore, noLimit, rename(String), delete }

/// Gets and changes a person's tasks and sessions. Errors are sentences to show.
@MainActor protocol Besides: AnyObject {
    /// Puts more of them into the household's list. `words`: that are in it. Gives those that were found, and whether there are more.
    func tasks(of bot: String, words: String, more: Bool) async throws -> (found: [String], more: Bool)
    func sessions(more: Bool) async throws -> Bool
    /// A new session with a bot. Gives its chat.
    func begin(with bot: String) async throws -> String
    func act(_ act: BesideAct, on chat: String) async throws
    /// Has its messages come, and keeps them current.
    func conversation(_ chat: String) -> Conversation?
    /// Gets one that isn't known here yet.
    func find(_ chat: String) async throws
}

extension Error {
    /// For the person.
    var inWords: String { (self as? Refused)?.why ?? String(localized: "Fenir can’t be reached. Try again when it’s back.") }
}
