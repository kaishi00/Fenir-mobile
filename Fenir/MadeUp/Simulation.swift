import Foundation

enum AnswerPart: Equatable, Sendable {
    case step(Step)
    case word(String)
}

/// Where the example's answers come from.
@MainActor protocol Answering {
    /// What a bot does and then the words of its answer, as they come. Until the first part it is thinking.
    func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart>
}

/// Plays a server for one conversation of the example.
@MainActor final class Simulation: Talking {
    private weak var conversation: Conversation?
    private var messages: [Message]
    private var hasNews: Bool
    private let work: String?
    private let source: any Answering
    private var running: (answer: String, task: Task<Void, Never>)?
    private var lastID: Int

    init(_ conversation: Conversation, messages: [Message], hasNews: Bool, work: String?, source: any Answering) {
        self.conversation = conversation
        self.messages = messages
        self.hasNews = hasNews
        self.work = work
        self.source = source
        lastID = messages.compactMap { Int($0.id) }.max() ?? 0
        show()
    }

    func send(_ text: String, spokenSeconds: Int?, way _: Sending) {
        stop()
        let mine = add(.mine(Mine(text, spokenSeconds: spokenSeconds)))
        begin(after: mine, said: text, spoken: spokenSeconds != nil)
    }

    func plan(_: String, _: PlanAct) {} // the example has none
    func decide(_ message: String, _ decision: Decision) {
        guard let at = messages.firstIndex(where: { $0.id == message }) else { return }
        switch messages[at].kind {
        case .approval(let approval): messages[at].kind = .decided(Decided(title: approval.title, words: approval.said(decision), allowed: decision != .declined))
        case .question(let question): messages[at].kind = .decided(Decided(title: question.title, words: decision.name, allowed: true))
        default: return
        }
        show()
        if decision != .declined { begin(after: nil, said: decision.name, spoken: false) }
    }

    func stop() {
        guard let running else { return }
        running.task.cancel()
        self.running = nil
        update(running.answer) { if $0.text.isEmpty { $0.text = $0.steps.isEmpty ? String(localized: "You stopped this before it began.") : String(localized: "You stopped this.") } }
        finish(running.answer)
    }

    func looked(_ isOpen: Bool) {
        if isOpen { hasNews = false }
        show()
    }

    /// The example hears words, and keeps no sound.
    func say(_ spoken: Spoken, way _: Sending) {}
    func writeOut(_ spoken: Spoken) {}
    func goOnWithoutWords(_ message: String) {}
    func tryAgain(_ message: String) {}
    func takeBack(_ message: String) -> String? { nil }
    func askAgain(_ message: String) {}
    func loadOlder() {}
    /// The example keeps none.
    func attach(_ picked: [Picked]) async -> [String] { picked.map(\.name) }
    func detach(_ file: String) {}
    func picture(_ file: String) async -> Data? { nil }
    func whole(_ file: Attached) async throws -> URL { throw NoAnswer() }

    private func add(_ kind: Message.Kind) -> String {
        lastID += 1
        messages.append(Message(id: String(lastID), at: .now, kind: kind))
        return String(lastID)
    }

    private func begin(after mine: String?, said: String, spoken: Bool) {
        guard let id = conversation?.id else { return }
        if let running {
            // The new answer goes on from here, so the one before ends, or stays away if it said nothing yet.
            running.task.cancel()
            self.running = nil
            messages.removeAll { if $0.id == running.answer, case .answer(let it) = $0.kind { it.text.isEmpty && it.steps.isEmpty } else { false } }
            finish(running.answer)
        }
        let answer = add(.answer(Answer(text: "", state: .thinking)))
        show(.thinks, mine: mine)
        let began = Date.now
        let parts = source.answer(to: said, spoken: spoken, in: id)
        running = (answer, Task { [weak self] in
            for await part in parts {
                guard let self, !Task.isCancelled, self.running?.answer == answer else { return }
                switch part {
                case .step(let step):
                    self.update(answer) { $0.steps.append(step) }
                    self.show(.works(step.kind.doing))
                case .word(let word):
                    self.update(answer) {
                        if $0.state == .thinking, !$0.steps.isEmpty { $0.workedSeconds = max(1, Int(Date.now.timeIntervalSince(began))) }
                        $0.text += $0.text.isEmpty ? word : " " + word
                        $0.state = .writing
                    }
                    self.show(.writes)
                }
            }
            guard let self, !Task.isCancelled, self.running?.answer == answer else { return }
            self.running = nil
            self.finish(answer)
        })
    }

    private func update(_ answer: String, _ change: (inout Answer) -> Void) {
        // It is nearly always the last one.
        guard let at = messages.lastIndex(where: { $0.id == answer }), case .answer(var value) = messages[at].kind else { return }
        change(&value)
        messages[at].kind = .answer(value)
    }

    private func finish(_ answer: String) {
        update(answer) { $0.state = .done }
        if conversation?.isOpen == false { hasNews = true }
        show()
    }

    private func show(_ activity: Activity? = nil, mine: String? = nil) {
        guard let conversation else { return }
        let waits = messages.contains(where: \.waitsForPerson)
        let now = running != nil ? conversation.activity : waits ? .needsYou : hasNews ? .hasNews : work.map(Activity.works) ?? .rests
        conversation.show(bot: conversation.bot, activity: activity ?? now)
        conversation.show(messages, mine: mine)
    }
}
