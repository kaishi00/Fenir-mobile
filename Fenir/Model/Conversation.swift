import Foundation
import Observation
import UIKit

struct Bot: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var role: String
    var face: Face
    var color: BotColor

    enum Face: Equatable, Sendable {
        case drawn(Drawing)
        /// The person's own.
        case picture(UIImage)

        /// What it gives its bot's place.
        var color: BotColor {
            switch self {
            case .drawn(let drawing): drawing.color
            case .picture(let picture): picture.strongestColor ?? .gray
            }
        }
    }
}

struct Message: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case mine(String, spokenSeconds: Int?)
        case answer(Answer)
        case approval(Approval)
        case question(Question)
        case decided(Decision)
    }

    let id: Int
    var at: Date
    var kind: Kind
}

/// What the person said to something that waited.
enum Decision: Equatable, Sendable {
    case once, declined
    /// One of a question's own choices, in the bot's words.
    case choice(String)

    var allows: Bool { self != .declined }
    /// As it is shown. What is done about it never depends on this.
    var words: String {
        switch self {
        case .once: String(localized: "Run once")
        case .declined: String(localized: "Don’t run")
        case .choice(let choice): choice
        }
    }
    fileprivate var said: String {
        switch self {
        case .once: "once"
        case .declined: "declined"
        case .choice(let choice): choice
        }
    }
}

struct Answer: Equatable, Sendable {
    enum State: Equatable, Sendable { case thinking, writing, done }
    var text: String
    var state = State.done
    var table: [[String]]?
    var gauge: Gauge?
    /// What the bot did before it wrote, in the order in which it happened.
    var steps: [Step] = []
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
        case search, read, run

        /// The same in one word, for places without room.
        var doing: String {
            switch self {
            case .search: String(localized: .searching)
            case .read: String(localized: .reading)
            case .run: String(localized: .running)
            }
        }

        fileprivate func did(_ count: Int) -> String {
            // Their plurals are in Shared/Localizable.xcstrings. They stand in a list, so they begin small.
            switch self {
            case .search: count == 2 ? String(localized: "searched twice") : String(localized: "searched \(count) times")
            case .read: String(localized: "read \(count) pages")
            case .run: String(localized: "ran \(count) commands")
            }
        }
    }

    var kind: Kind
    /// In the bot's own words. Only ever shown: it is the model's text, so it allows nothing.
    var purpose: String
    /// The thing itself: what it searches for, the page, the command.
    var detail: String
}

enum AnswerPart: Equatable, Sendable {
    case step(Step)
    case word(String)
}

struct Gauge: Equatable, Sendable {
    var value: Double
    var normal: ClosedRange<Double>
    var scale: ClosedRange<Double>
    var unit: String
}

struct Approval: Equatable, Sendable {
    var title: String
    var about: String
    var command: String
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

/// Where answers come from. Made up for now, a server later.
@MainActor protocol Answering {
    /// What a bot does and then the words of its answer, as they come. Until the first part it is thinking.
    func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart>
}

/// One conversation. The transcript on screen follows `changed`, so that a word that arrives redraws only
/// its own answer. Everything else on screen reads the few observed values, which rarely change.
@MainActor @Observable final class Conversation: Identifiable {
    enum Change: Equatable {
        case began(answer: Int, mine: Int?) // an answer starts, usually after what the person said
        case worked(Int)
        case wrote(Int)
        case finished(Int)
        case replaced
    }

    nonisolated let id: String
    let bot: Bot
    private(set) var activity: Activity = .rests
    /// The approval or question that waits for the person.
    private(set) var waiting: Message?
    private(set) var hasNews: Bool
    private(set) var isAnswering = false

    @ObservationIgnored private(set) var messages: [Message]
    @ObservationIgnored var changed: ((Change) -> Void)?
    /// Whether the person is looking at it now.
    @ObservationIgnored var isOpen = false { didSet { if isOpen { hasNews = false; settle() } } }
    @ObservationIgnored private let source: any Answering
    @ObservationIgnored private let work: String?
    @ObservationIgnored private var running: (answer: Int, task: Task<Void, Never>)?
    @ObservationIgnored private var lastID: Int

    init(bot: Bot, messages: [Message], hasNews: Bool = false, work: String? = nil, source: any Answering) {
        id = bot.id
        self.bot = bot
        self.messages = messages
        self.hasNews = hasNews
        self.work = work
        self.source = source
        lastID = messages.map(\.id).max() ?? 0
        settle()
    }

    func send(_ text: String, spokenSeconds: Int? = nil) {
        stop()
        let mine = add(.mine(text, spokenSeconds: spokenSeconds))
        begin(after: mine, said: text, spoken: spokenSeconds != nil)
    }

    /// The person decided about something that waited.
    func decide(_ message: Int, _ decision: Decision) {
        guard let at = messages.firstIndex(where: { $0.id == message }), waiting?.id == message else { return }
        messages[at].kind = .decided(decision)
        settle()
        changed?(.replaced)
        if decision.allows { begin(after: nil, said: decision.said, spoken: false) }
    }

    func stop() {
        guard let running else { return }
        running.task.cancel()
        self.running = nil
        update(running.answer) { if $0.text.isEmpty { $0.text = $0.steps.isEmpty ? String(localized: "You stopped this before it began.") : String(localized: "You stopped this.") } }
        finish(running.answer)
    }

    private func add(_ kind: Message.Kind) -> Int {
        lastID += 1
        messages.append(Message(id: lastID, at: .now, kind: kind))
        return lastID
    }

    private func begin(after mine: Int?, said: String, spoken: Bool) {
        let answer = add(.answer(Answer(text: "", state: .thinking)))
        activity = .thinks
        isAnswering = true
        changed?(.began(answer: answer, mine: mine))
        let began = Date.now
        let parts = source.answer(to: said, spoken: spoken, in: id)
        running = (answer, Task { [weak self] in
            for await part in parts {
                guard let self, !Task.isCancelled, self.running?.answer == answer else { return }
                switch part {
                case .step(let step):
                    self.activity = .works(step.kind.doing)
                    self.update(answer) { $0.steps.append(step) }
                    self.changed?(.worked(answer))
                case .word(let word):
                    if self.activity != .writes { self.activity = .writes }
                    self.update(answer) {
                        if $0.state == .thinking, !$0.steps.isEmpty { $0.workedSeconds = max(1, Int(Date.now.timeIntervalSince(began))) }
                        $0.text += $0.text.isEmpty ? word : " " + word
                        $0.state = .writing
                    }
                    self.changed?(.wrote(answer))
                }
            }
            guard let self, !Task.isCancelled, self.running?.answer == answer else { return }
            self.running = nil
            self.finish(answer)
        })
    }

    private func update(_ answer: Int, _ change: (inout Answer) -> Void) {
        // It is nearly always the last one.
        guard let at = messages.lastIndex(where: { $0.id == answer }), case .answer(var value) = messages[at].kind else { return }
        change(&value)
        messages[at].kind = .answer(value)
    }

    private func finish(_ answer: Int) {
        update(answer) { $0.state = .done }
        isAnswering = false
        if !isOpen { hasNews = true }
        settle()
        changed?(.finished(answer))
    }

    private func settle() {
        waiting = messages.last { message in
            switch message.kind {
            case .approval, .question: true
            default: false
            }
        }
        if running != nil { return }
        activity = waiting != nil ? .needsYou : hasNews ? .hasNews : work.map(Activity.works) ?? .rests
    }
}
