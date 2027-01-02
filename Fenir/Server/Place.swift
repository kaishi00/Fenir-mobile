import Foundation

/// Where what Fenir says stands in a chat. Messages come in the order in which they began, and an answer goes on after it
/// began: what a task reports meanwhile would stand below it, and the answer would grow above that, in the middle of the
/// page. The web app places them by the same rules.
struct Placed: Equatable {
    /// One below the other.
    var rows: [Wire.Message] = []
    /// By the ID of an answer, what came of the tasks that it started. That stands in the answer.
    var within: [String: [Wire.Message]] = [:]

    init(_ all: [Wire.Message]) {
        var last: Wire.Message?
        for (i, message) in all.enumerated() {
            let shows = Self.shows(message)
            if message.from == .fenir, shows, let card = message.card {
                let before = all[..<i], by = Self.writtenThen(before, message)
                if card.kind == "task" {
                    if let task = card.task, let from = before.last(where: { $0.started(task) }), card.then == true || from.id == by?.id || from.id == last?.id {
                        within[from.id, default: []].append(message)
                        continue
                    }
                    // It has said something newer.
                    if let task = card.task, all[(i + 1)...].contains(where: { $0.card?.kind == "task" && $0.card?.task == task }) { continue }
                }
                if let by, let at = rows.firstIndex(where: { $0.id == by.id }) {
                    rows.insert(message, at: at)
                    continue
                }
            }
            rows.append(message)
            if shows { last = message }
        }
    }

    /// What is only there for the bot isn't something that was said in between.
    private static func shows(_ message: Wire.Message) -> Bool {
        switch message.from {
        case .person: true
        case .model: message.state != .steered || !message.text.isEmpty || !message.did.isEmpty
        case .fenir: message.card.map { !["part", "check", "how", "then"].contains($0.kind) } ?? false
        }
    }

    /// The answer that was being written when it came. An older Fenir doesn't say. Then it goes by how long its steps took.
    private static func writtenThen(_ before: ArraySlice<Wire.Message>, _ message: Wire.Message) -> Wire.Message? {
        if let during = message.during { return before.last { $0.from == .model && $0.id == during } }
        guard let last = before.last(where: { $0.from == .model }), let work = last.work, message.created <= last.created + work.ms else { return nil }
        return last
    }
}

private extension Wire.Message {
    func started(_ task: String) -> Bool {
        from == .model && did.contains { if case .task(let it) = $0 { it.task == task } else { false } }
    }
}

extension TaskStatus {
    /// By the server's names. Nil for one that only a newer server has.
    init?(state: String?, why: String?) {
        switch (state.flatMap(Wire.Job.State.init), why) {
        case (.queued, _): self = .queued
        case (.running, _): self = .running
        case (.waiting, "model"): self = .waitsForModel
        case (.waiting, "others"): self = .waitsForOthers
        case (.waiting, "limit"): self = .outOfTokens
        case (.waiting, "approval"): self = .needsApproval
        case (.waiting, _): self = .needsYou
        case (.done, _): self = .done
        case (.partly, _): self = .partly
        case (.failed, _): self = .failed
        case (.stopped, _): self = .stopped
        case (nil, _): return nil
        }
    }
}

extension TaskLine {
    /// How one is now that an answer started. `came`: what came of those of this answer.
    init(_ did: Wire.Did.Task, came: [Wire.Message], in known: Known) {
        let card = came.last { $0.card?.task == did.task }, now = known.state.chats[did.task], job = now?.task
        let state = job?.state.rawValue ?? did.state
        // It can have gone on since it said that.
        let said = card?.card?.state == state ? card : nil
        self.init(task: did.task, title: did.title, status: TaskStatus(state: state, why: job == nil ? did.why ?? said?.card?.why : job?.why))
        if now?.doing == .asks { status = .needsApproval }
        if let said { tell(said) }
    }

    /// One that no answer here started, or that the person has to know of now.
    init(_ message: Wire.Message, _ card: Wire.Card, in known: Known) {
        // Nobody else says what came of a scheduled one, and in the task itself there is nowhere else to read it.
        if card.task == message.chat || card.task.flatMap({ known.state.chats[$0]?.task?.schedule }) != nil {
            self.init(result: message, card)
            return
        }
        self.init(task: card.task, title: card.title ?? "", status: TaskStatus(state: card.state, why: card.why))
        // What it asked is settled once it goes on.
        if status?.needsPerson == true, let now = card.task.flatMap({ known.state.chats[$0] }), let job = now.task, job.state.rawValue != card.state {
            status = now.doing == .asks ? .needsApproval : TaskStatus(state: job.state.rawValue, why: job.why)
        } else { tell(message) }
    }

    /// What came of a scheduled task, which is told where the person wants it.
    init(result message: Wire.Message, _ card: Wire.Card) {
        self.init(task: card.task, title: card.title ?? "", status: TaskStatus(state: card.state, why: card.why))
        if card.why == "unsaid" { text = String(localized: "It ended without saying whether all of it is done.") }
        report = Written.plain(message.text)
        files = Self.files(card)
    }

    private mutating func tell(_ message: Wire.Message) {
        if status != .done { text = Written.plain(message.text).trimmingCharacters(in: .whitespacesAndNewlines) }
        files = message.card.map(Self.files) ?? []
    }

    private static func files(_ card: Wire.Card) -> [Attached] { (card.files ?? []).map(Talk.attached) }
}
