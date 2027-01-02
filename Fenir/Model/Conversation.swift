import Foundation
import Observation
import UIKit

struct Bot: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var role: String
    var face: Face
    var color: BotColor
    /// Its own picture as it moves, once that is here. `face` is how it begins.
    var moving: Moving?

    /// One ID is always the same picture.
    struct Moving: Equatable, Sendable {
        var id: String
        var data: Data
        static func == (a: Moving, b: Moving) -> Bool { a.id == b.id }
    }

    enum Face: Equatable, Sendable {
        case drawn(Drawing)
        /// The first letter of its name, in front of a deep shade of its color.
        case letter(String, BotColor)
        /// The person's own.
        case picture(UIImage)

        /// What it gives its bot's place.
        var color: BotColor {
            switch self {
            case .drawn(let drawing): drawing.color
            case .letter(_, let color): color
            case .picture(let picture): picture.strongestColor ?? .gray
            }
        }
    }
}

struct Message: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case mine(Mine)
        case answer(Answer)
        case approval(Approval)
        case question(Question)
        case decided(Decided)
        case note(Note)
        case task(TaskLine)
        case planning(Planning)
        case reminder(Reminder)
    }

    let id: String
    var at: Date
    var kind: Kind
}

/// What the person said.
struct Mine: Equatable, Sendable {
    /// What is known of the words of something that was spoken.
    enum Voice: Equatable, Sendable {
        /// Of 100, how much of it is written out.
        case waits(Int?)
        case done, nobody
        case failed(String)
    }
    /// Nothing is said of one that arrived.
    enum State: Equatable, Sendable {
        case sent
        /// Fenir hasn't said that it has it. Nothing is said of that as long as it just left.
        case leaving
        /// The same, for longer than usual.
        case sending
        /// The one before it has to arrive first.
        case behind
        /// Not tried yet, since there is no connection.
        case waits
        /// It may have arrived. It goes out again until the server says so, and is never there twice.
        case unsure
        /// The server has it, and it isn't in the chat yet.
        case queued(InQueue)
        case refused(String)
    }
    var text: String
    var spokenSeconds: Int?
    /// Nil for what was typed, and for words that came at once.
    var voice: Voice?
    var files: [Attached] = []
    var state = State.sent

    init(_ text: String, spokenSeconds: Int? = nil, voice: Voice? = nil, files: [Attached] = [], state: State = .sent) {
        self.text = text
        self.voice = voice
        self.spokenSeconds = spokenSeconds
        self.files = files
        self.state = state
    }
}

/// What Fenir itself says in a chat, such as what was passed on to a task.
struct Note: Equatable, Sendable {
    /// The task that it is about.
    var task: String?
    var title: String
    var about: String?
    var text: String
}

/// What the person says to something that waits.
enum Decision: Equatable, Sendable {
    case once, chat, always, happened, again, declined
    /// One of a question's own choices, in the bot's words.
    case choice(String)

    /// As the server knows it. Nothing that is shown is ever sent.
    var name: String {
        switch self {
        case .once: "once"
        case .chat: "chat"
        case .always: "always"
        case .happened: "happened"
        case .again: "again"
        case .declined: "declined"
        case .choice(let choice): choice
        }
    }
    init?(name: String) {
        guard let it = [Decision.once, .chat, .always, .happened, .again, .declined].first(where: { $0.name == name }) else { return nil }
        self = it
    }
}

/// What was decided, as one line. `allowed` is for its sign.
struct Decided: Equatable, Sendable {
    var title: String
    var words: String
    var allowed: Bool
}

struct Answer: Equatable, Sendable {
    enum State: Equatable, Sendable { case thinking, writing, done }
    /// Why one is over that isn't simply done.
    struct End: Equatable, Sendable {
        var title: String
        var why: String?
        /// The person can have it asked again.
        var canAskAgain = false
    }
    var text: String
    var state = State.done
    var end: End?
    /// Those that it made.
    var files: [Attached] = []
    /// Those that it started, as they are now. They stand above its words, so that what it says comes last.
    var tasks: [TaskLine] = []
    /// All that it ran, in the order in which they began.
    var commands: [Ran] = []
    /// Why it doesn't go on right now, though it will.
    var waitsFor: String?
    var table: [[String]]?
    var gauge: Gauge?
    /// What the bot did before it wrote, in the order in which it happened.
    var steps: [Step] = []
    /// The last of the steps is over too.
    var isBetweenSteps = false
    var workedSeconds: Int?

    /// "Searched twice, read 2 pages, 6 s". Nil when it only thought.
    var workInShort: String? {
        guard !steps.isEmpty, state != .thinking else { return nil }
        var parts = Step.Kind.allCases.compactMap { kind -> String? in
            let count = steps.count { $0.kind == kind }
            return count == 0 ? nil : kind.did(count)
        }
        if let workedSeconds { parts.append(String(localized: "\(workedSeconds) s", comment: "Seconds")) }
        let line = parts.formatted(.list(type: .and, width: .narrow))
        return line.prefix(1).localizedUppercase + line.dropFirst()
    }
}

/// One thing a bot does while it works on an answer.
struct Step: Equatable, Sendable {
    enum Kind: CaseIterable, Sendable {
        case search, read, run, browse, recall, other

        /// The same in one word, for places without room.
        var doing: String {
            switch self {
            case .search: String(localized: .searching)
            case .read: String(localized: .reading)
            case .run: String(localized: .running)
            case .browse: String(localized: .browsing)
            case .recall: String(localized: .remembering)
            case .other: String(localized: .working)
            }
        }

        fileprivate func did(_ count: Int) -> String {
            // Their plurals are in Shared/Localizable.xcstrings. They stand in a list, so they begin small.
            switch self {
            case .search: count == 2 ? String(localized: "searched twice") : String(localized: "searched \(count) times")
            case .read: String(localized: "read \(count) pages")
            case .run: String(localized: "ran \(count) commands")
            case .browse: String(localized: "used its browser")
            case .recall: String(localized: "looked into its memory")
            case .other: String(localized: "used \(count) other tools")
            }
        }
    }

    var kind: Kind
    /// In the bot's own words. Only ever shown: it is the model's text, so it allows nothing.
    var purpose: String
    /// The thing itself: what it searches for, the page, the command.
    var detail: String
}

struct Gauge: Equatable, Sendable {
    var value: Double
    var normal: ClosedRange<Double>
    var scale: ClosedRange<Double>
    var unit: String
}

/// A bot asks before it does something.
struct Approval: Equatable, Sendable {
    /// What it is about changes the words on its buttons. `atBrowser`: the person does something in the bot's browser.
    /// `older`: a task would begin from older code. `unknown`: something that only a newer app can show.
    enum Of: String, Equatable, Sendable {
        case command, site, doubt, resume, file, push, merge, repository, machine, access, browser, older, atBrowser = "at-browser", unknown
    }
    var title: String
    var about: String
    var command: String?
    var of = Of.command
    /// The kinds of yes there are, the usual one first.
    var may: [Decision] = [.once]
    /// The bot that it does this for, by its name, if it isn't for the person. An "always" counts only for that one.
    var giver: String?
    /// What else there is to know before one says yes.
    var more: String?
    /// The answer is on its way.
    var isSaying = false
    /// Why the answer didn't count, if it didn't.
    var problem: String?

    /// A task that would begin from older code waits for the newest anyway, so there is nothing to say no to.
    var canDecline: Bool { of != .older }

    func says(_ decision: Decision) -> String {
        switch decision {
        case .once:
            switch of {
            case .resume: String(localized: "Go on")
            case .atBrowser: String(localized: "It’s done")
            case .push: String(localized: "Push it")
            case .merge: String(localized: "Bring it in")
            case .repository: String(localized: "Add it")
            case .older: String(localized: "Begin anyway")
            case .access: String(localized: "Change it")
            case .command, .site, .doubt, .file, .machine, .browser, .unknown: String(localized: "Run once")
            }
        case .chat: of == .file ? String(localized: "Give it the file") : String(localized: "For this chat")
        case .always:
            switch (of, giver) {
            case (.browser, _): String(localized: "Allow from now on")
            case (.command, nil): String(localized: "Always run exactly this")
            case (.command, let giver?): String(localized: "Always run exactly this for \(giver)")
            case (.push, nil): String(localized: "Always for this repository")
            case (.push, let giver?): String(localized: "Always for this repository, for \(giver)")
            case (.machine, nil): String(localized: "Always on this machine")
            case (.machine, let giver?): String(localized: "Always on this machine, for \(giver)")
            case (_, nil): String(localized: "Always allow this")
            case (_, let giver?): String(localized: "Always allow this for \(giver)")
            }
        case .happened: String(localized: "It worked")
        case .again: String(localized: "Run it again")
        case .declined:
            switch of {
            case .resume: String(localized: "Leave it stopped")
            case .doubt: String(localized: "Leave it")
            case .file: String(localized: "Don’t give it")
            case .atBrowser: String(localized: "Go on without it")
            case .browser, .unknown: String(localized: "Don’t allow")
            case .push: String(localized: "Don’t push")
            case .merge: String(localized: "Not yet")
            case .repository: String(localized: "Don’t add it")
            case .access: String(localized: "Leave it as it is")
            case .command, .site, .machine, .older: String(localized: "Don’t run")
            }
        case .choice(let choice): choice
        }
    }

    /// `answer`: nil when nobody gave one in time.
    func said(_ answer: Decision?) -> String {
        switch (answer, of) {
        case (.once, .resume): String(localized: "You let it go on.")
        case (.once, .atBrowser): String(localized: "You said that it’s done.")
        case (.once, .access): String(localized: "You had it changed.")
        case (.once, _): String(localized: "You allowed it once.")
        case (.chat, _): String(localized: "You allowed it for this chat.")
        case (.always, _): giver.map { String(localized: "You allowed it for all work from \($0).") } ?? String(localized: "You allowed it for good.")
        case (.happened, _): String(localized: "You said that it worked.")
        case (.again, _): String(localized: "You had it run again.")
        case (.declined, .resume): String(localized: "You left it stopped.")
        case (.declined, .doubt): String(localized: "You left it at that.")
        case (.declined, .file): String(localized: "You said no, so the site didn’t get it.")
        case (.declined, .atBrowser): String(localized: "You had it go on without.")
        case (.declined, .browser): String(localized: "You said no, so it wasn’t used.")
        case (.declined, .repository): String(localized: "You said no, so it wasn’t added.")
        case (.declined, .access): String(localized: "You said no, so nothing was changed.")
        case (.declined, .push), (.declined, .merge), (.declined, .unknown): String(localized: "You said no, so it wasn’t done.")
        case (.declined, _): String(localized: "You said no, so it didn’t run.")
        case (.choice(let choice), _): String(localized: "You said: \(choice)")
        case (nil, .resume): String(localized: "Nobody said yes, so it stayed stopped.")
        case (nil, .doubt): String(localized: "Nobody said, so it didn’t run again.")
        case (nil, .file): String(localized: "Nobody allowed it, so the site didn’t get it.")
        case (nil, .atBrowser): String(localized: "Nobody said whether it’s done.")
        case (nil, .browser): String(localized: "Nobody allowed it, so it wasn’t used.")
        case (nil, .repository): String(localized: "Nobody allowed it, so it wasn’t added.")
        case (nil, .access): String(localized: "Nobody allowed it, so nothing was changed.")
        case (nil, .older): String(localized: "Nobody allowed it, so nothing was begun.")
        case (nil, .push), (nil, .merge), (nil, .unknown): String(localized: "Nobody allowed it, so it wasn’t done.")
        case (nil, _): String(localized: "Nobody allowed it, so it didn’t run.")
        }
    }
}

struct Question: Equatable, Sendable {
    var title: String
    var about: String
    var choices: [String]
}

/// What a bot is doing, as its signs and its picture show it.
enum Activity: Equatable, Sendable {
    case rests, thinks, writes, works(String), needsYou, hasNews
}

/// Carries out what the person does in a conversation, and keeps the conversation at what came of it. A server, or the example.
@MainActor protocol Talking: AnyObject {
    func send(_ text: String, spokenSeconds: Int?, way: Sending)
    /// Sends what was said as it is.
    func say(_ spoken: Spoken, way: Sending)
    /// With one that waits for the bot. Gives its words if the person wants them back.
    func turn(_ message: String, _ act: InQueue.Act) async -> String?
    /// Has it written out for the message box.
    func writeOut(_ spoken: Spoken)
    /// The bot gets a message whose words don't come without them.
    func goOnWithoutWords(_ message: String)
    func stop()
    func decide(_ message: String, _ decision: Decision)
    /// With a reminder that came, or with what a bot did with one.
    func plan(_ message: String, _ act: PlanAct)
    /// One of the person's own that was refused.
    func tryAgain(_ message: String)
    /// Takes one back that surely didn't arrive, and gives its words.
    func takeBack(_ message: String) -> String?
    /// Has an answer that broke off asked for again.
    func askAgain(_ message: String)
    func loadOlder()
    /// Into the message box. Gives the names of those that couldn't be taken in.
    func attach(_ picked: [Picked]) async -> [String]
    func detach(_ file: String)
    /// What a picture looks like, small.
    func picture(_ file: String) async -> Data?
    /// All of a file, on this phone.
    func whole(_ file: Attached) async throws -> URL
    /// Whether the person is looking at the conversation.
    func looked(_ isOpen: Bool)
    /// A command and all that it started.
    func stop(command: String, of message: String)
    /// All that one printed, on this phone.
    func output(of command: String) async throws -> URL
    /// Whether a command ever ran here, which may have left files on the computer it ran on.
    func hasRun() async throws -> Bool
    /// Those files go. The chat stays.
    func clearFiles() async throws
}

/// The example runs nothing.
extension Talking {
    func turn(_ message: String, _ act: InQueue.Act) async -> String? { nil }
    func stop(command: String, of message: String) {}
    func output(of command: String) async throws -> URL { throw NoAnswer() }
    func hasRun() async throws -> Bool { false }
    func clearFiles() async throws { throw NoAnswer() }
}

/// One conversation. The transcript on screen follows `changed`, so that a word that arrives redraws only
/// its own answer. Everything else on screen reads the few observed values, which rarely change.
@MainActor @Observable final class Conversation: Identifiable {
    enum Change: Equatable {
        /// New ones at the end. `mine`: the one the person has just sent from this phone.
        case came([String], mine: String?)
        case worked(String)
        case wrote(String)
        case finished(String)
        /// It finished along with something that had all of it drawn anew.
        case ended(String)
        /// How the tasks are that this answer started.
        case tasks(String)
        /// How the commands are that ran for this answer.
        case commands(String)
        /// Older ones, before all that were there.
        case older
        case replaced
    }

    nonisolated let id: String
    private(set) var bot: Bot
    /// What it is, if it isn't the bot's own one.
    private(set) var beside: Beside?
    private(set) var activity: Activity = .rests
    /// The approval or question that waits for the person.
    private(set) var waiting: Message?
    private(set) var isAnswering = false
    /// What a message can do now besides going in by itself. None while the bot rests.
    private(set) var ways: [Sending] = []
    /// There has been no connection for long enough to say so.
    private(set) var isOffline = false
    /// Its messages are on their way for the first time.
    private(set) var isLoading = false

    /// What is in its message box besides words.
    private(set) var attached: [Attached] = []

    /// The commands of each answer, for a page that shows them while they go on.
    private(set) var commands: [String: [Ran]] = [:]

    @ObservationIgnored private(set) var messages: [Message] = []
    @ObservationIgnored private(set) var hasOlder = false
    @ObservationIgnored var changed: ((Change) -> Void)?
    /// Whether the person is looking at it now.
    @ObservationIgnored var isOpen = false { didSet { if isOpen != oldValue { talk?.looked(isOpen) } } }
    /// Keeps itself to this conversation, which mustn't be kept by it.
    @ObservationIgnored var talk: (any Talking)?

    /// `id`: of the chat it is. The example's are called as their bots.
    init(id: String, bot: Bot) {
        self.id = id
        self.bot = bot
    }

    func send(_ text: String, spokenSeconds: Int? = nil, way: Sending = .steer) { talk?.send(text, spokenSeconds: spokenSeconds, way: way) }
    func say(_ spoken: Spoken, way: Sending = .steer) { talk?.say(spoken, way: way) }
    func turn(_ message: String, _ act: InQueue.Act) async -> String? { await talk?.turn(message, act) }
    func writeOut(_ spoken: Spoken) { talk?.writeOut(spoken) }
    func goOnWithoutWords(_ message: String) { talk?.goOnWithoutWords(message) }
    func stop() { talk?.stop() }
    func decide(_ message: String, _ decision: Decision) { if waiting(message) != nil { talk?.decide(message, decision) } }
    func plan(_ message: String, _ act: PlanAct) { talk?.plan(message, act) }
    func tryAgain(_ message: String) { talk?.tryAgain(message) }
    func takeBack(_ message: String) -> String? { talk?.takeBack(message) }
    func askAgain(_ message: String) { talk?.askAgain(message) }
    func loadOlder() { if hasOlder { talk?.loadOlder() } }
    func attach(_ picked: [Picked]) async -> [String] { await talk?.attach(picked) ?? picked.map(\.name) }
    func detach(_ file: String) { talk?.detach(file) }
    func picture(_ file: String) async -> Data? { await talk?.picture(file) }
    func whole(_ file: Attached) async throws -> URL {
        guard let talk else { throw NoAnswer() }
        return try await talk.whole(file)
    }
    func stop(command: String, of message: String) { talk?.stop(command: command, of: message) }
    func output(of command: String) async throws -> URL {
        guard let talk else { throw NoAnswer() }
        return try await talk.output(of: command)
    }
    func hasRun() async throws -> Bool { try await talk?.hasRun() ?? false }
    func clearFiles() async throws {
        guard let talk else { throw NoAnswer() }
        try await talk.clearFiles()
    }
    func show(beside: Beside?) { if self.beside != beside { self.beside = beside } }
    func show(attached: [Attached]) { if self.attached != attached { self.attached = attached } }

    private func waiting(_ id: String) -> Message? { messages.last { $0.id == id && $0.waitsForPerson } }

    /// How it is now. Only what differs is drawn again.
    func show(bot: Bot, activity: Activity, hasOlder: Bool = false, isLoading: Bool = false, isOffline: Bool = false, ways: [Sending] = []) {
        let isOther = self.bot != bot
        if isOther { self.bot = bot }
        if self.activity != activity { self.activity = activity }
        if self.isLoading != isLoading { self.isLoading = isLoading }
        if self.isOffline != isOffline { self.isOffline = isOffline }
        if self.ways != ways { self.ways = ways }
        self.hasOlder = hasOlder
        if isOther { changed?(.replaced) }
    }

    /// `mine`: the one the person has just sent here.
    func show(_ new: [Message], mine: String? = nil) {
        let old = messages
        messages = new
        let wait = new.last(where: \.waitsForPerson)
        if waiting != wait { waiting = wait }
        var ran: [String: [Ran]] = [:]
        for message in new { if case .answer(let answer) = message.kind, !answer.commands.isEmpty { ran[message.id] = answer.commands } }
        if commands != ran { commands = ran }
        let answers = new.contains { if case .answer(let answer) = $0.kind { answer.state != .done } else { false } }
        if isAnswering != answers { isAnswering = answers }
        for change in Self.changes(from: old, to: new, mine: mine) { changed?(change) }
    }

    static func changes(from old: [Message], to new: [Message], mine: String? = nil) -> [Change] {
        let all = steps(from: old, to: new, mine: mine)
        guard all == [.replaced] else { return all }
        let writing = Set(old.filter { if case .answer(let answer) = $0.kind { answer.state != .done } else { false } }.map(\.id))
        return all + new.filter { if case .answer(let answer) = $0.kind { answer.state == .done && writing.contains($0.id) } else { false } }.map { .ended($0.id) }
    }
    private static func steps(from old: [Message], to new: [Message], mine: String?) -> [Change] {
        // Nearly always the same messages, with one of the last ones changed or some more at the end.
        if new.count >= old.count, zip(old, new).allSatisfy({ $0.id == $1.id }) {
            var all: [Change] = []
            for (was, now) in zip(old, new) where was.kind != now.kind {
                guard case .answer(var before) = was.kind, case .answer(let after) = now.kind else { return [.replaced] }
                // How its tasks are changes long after it was written.
                if before.tasks != after.tasks {
                    guard !after.tasks.isEmpty else { return [.replaced] }
                    all.append(.tasks(now.id))
                    before.tasks = after.tasks
                    if before == after { continue }
                }
                // A command can go on after the answer, and what was done for it leads to them.
                if before.commands != after.commands {
                    guard before.leadsToCommands == after.leadsToCommands || before.state != .done else { return [.replaced] }
                    all.append(.commands(now.id))
                    before.commands = after.commands
                    if before == after { continue }
                }
                guard before.state != .done else { return [.replaced] }
                // What it wrote can also be taken back, such as when it begins again.
                guard after.text.hasPrefix(before.text), before.files == after.files || after.state == .done else { return [.replaced] }
                if after.state == .done {
                    all.append(.finished(now.id))
                } else if before.text != after.text { all.append(.wrote(now.id)) } else { all.append(.worked(now.id)) }
            }
            let more = new[old.count...].map(\.id)
            if !more.isEmpty { all.append(old.isEmpty && mine == nil ? .replaced : .came(more, mine: mine)) }
            return all
        }
        if !old.isEmpty, new.count > old.count, zip(old.reversed(), new.reversed()).allSatisfy({ $0.id == $1.id && $0.kind == $1.kind }) { return [.older] }
        return [.replaced]
    }
}

extension Message {
    var waitsForPerson: Bool {
        switch kind {
        case .approval, .question: true
        default: false
        }
    }
}
