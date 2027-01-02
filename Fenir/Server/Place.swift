import Foundation

/// Where what Fenir says stands in a chat. Messages come in the order in which they began, and an answer goes on after it
/// began: what a task reports meanwhile would stand below it, and the answer would grow above that, in the middle of the
/// page. What only the server knows comes with each message (`during`, `then`). Where that stands on a screen is up to each
/// app, and the web app goes by the same rules.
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

    /// The answer that was being written when it came. An older Fenir doesn't say. Then it is one that is still written, or it
    /// goes by how long its steps took.
    private static func writtenThen(_ before: ArraySlice<Wire.Message>, _ message: Wire.Message) -> Wire.Message? {
        if let during = message.during { return before.last { $0.from == .model && $0.id == during } }
        guard let last = before.last(where: { $0.from == .model }) else { return nil }
        if last.state == .writing { return last }
        let (ended, isTooLong) = last.created.addingReportingOverflow(last.work?.ms ?? 0)
        return last.work != nil && !isTooLong && message.created <= ended ? last : nil
    }
}

private extension Wire.Message {
    func started(_ task: String) -> Bool {
        from == .model && did.contains { if case .task(let it) = $0 { it.task == task } else { false } }
    }
}

extension TaskStatus {
    /// By the server's names. Nil for one that only a newer server has.
    init?(state: String?, why: String?, can: Bool? = nil) {
        switch (state.flatMap(Wire.Job.State.init), why) {
        case (.queued, _): self = .queued
        case (.running, _): self = .running
        case (.waiting, "model"): self = .waitsForModel
        case (.waiting, "others"): self = .waitsForOthers
        case (.waiting, "limit"): self = .outOfTokens
        case (.waiting, "approval"): self = .needsApproval
        case (.waiting, nil): self = .waiting
        case (.waiting, _): self = .needsYou
        case (.done, _): self = .done
        case (.partly, _): self = .partly
        case (.failed, "before"): self = can == true ? .ready : .blocked
        case (.failed, _): self = .failed
        case (.stopped, _): self = .stopped
        case (nil, _): return nil
        }
    }
}

extension TaskLine {
    /// How one is now that an answer started. `came`: what came of those of this answer.
    init(_ did: Wire.Did.Task, came: [Wire.Message], in known: Known) {
        let card = came.last { $0.card?.task == did.task }, now = Now(did.task, in: known)
        // Without the list of tasks, whichever of the two is over knows more, and otherwise what was said later.
        let isOver = !["queued", "running", "waiting"].contains(did.state)
        let last = now ?? (isOver ? Now(state: did.state, why: did.why ?? card?.card?.why, can: did.can) : card?.card.map { Now(state: $0.state, why: $0.why) } ?? Now(state: did.state, why: did.why, can: did.can))
        self.init(task: did.task, title: did.title, last, card, in: known)
    }

    /// One that no answer here started, or that the person has to know of now.
    init(_ message: Wire.Message, _ card: Wire.Card, in known: Known) {
        // Nobody else says what came of a scheduled one, and in the task itself there is nowhere else to read it.
        if card.result == true || card.task == message.chat || card.task.flatMap({ known.state.chats[$0]?.task?.schedule }) != nil {
            self.init(result: message, card, in: known)
            return
        }
        self.init(task: card.task, title: card.title ?? "", card.task.flatMap { Now($0, in: known) } ?? Now(state: card.state, why: card.why), message, in: known)
    }

    /// How a task is, in the server's words.
    private struct Now {
        var state: String?, why: String?, can: Bool?, asks = false, last: String?

        init(state: String?, why: String?, can: Bool? = nil) { (self.state, self.why, self.can) = (state, why, can) }
        /// Nil for one that isn't in the list of tasks here.
        init?(_ task: String, in known: Known) {
            guard let chat = known.state.chats[task], let job = chat.task else { return nil }
            self.init(state: job.state.rawValue, why: job.why, can: job.can)
            (asks, last) = (chat.doing == .asks, job.last)
        }
    }

    /// `said`: what came of it last. It can have gone on since then, and then that is over.
    private init(task: String?, title: String, _ now: Now, _ said: Wire.Message?, in known: Known) {
        self.init(task: Self.there(task, known), title: title, status: now.asks ? .needsApproval : TaskStatus(state: now.state, why: now.why, can: now.can))
        let isStill = said?.card?.state == now.state && said?.card?.why == now.why
        if let card = said?.card { files = Self.files(card) }
        let words = Written.plain((isStill ? said?.text : nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch status {
        case .needsYou:
            // The list of tasks has how its newest words begin. If the message begins otherwise, it asked that an earlier time.
            let newest = (now.last ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isIt = newest.isEmpty || said?.text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(newest) == true
            text = isIt && !words.isEmpty ? words : Written.plain(newest).trimmingCharacters(in: .whitespacesAndNewlines)
        case .needsApproval, .outOfTokens: text = words
        case .failed, .blocked: text = words.isEmpty ? Beside.ended(now.state, now.why) ?? "" : words
        // What one that did only a part has to report stays in it too.
        case .partly: text = Beside.ended(now.state, now.why) ?? ""
        default: break
        }
    }

    /// What came of a scheduled task, which is told where the person wants it.
    init(result message: Wire.Message, _ card: Wire.Card, in known: Known) {
        self.init(task: Self.there(card.task, known), title: card.title ?? "", status: TaskStatus(state: card.state, why: card.why))
        text = Beside.ended(card.state, card.why) ?? ""
        report = Written.plain(message.text)
        files = Self.files(card)
    }

    /// One that was deleted opens nothing.
    private static func there(_ task: String?, _ known: Known) -> String? { task.flatMap { known.state.gone.contains($0) ? nil : $0 } }
    private static func files(_ card: Wire.Card) -> [Attached] { (card.files ?? []).map(Talk.attached) }
}
