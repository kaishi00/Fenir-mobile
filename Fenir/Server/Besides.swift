import Foundation

extension Beside {
    init(_ chat: Wire.Chat, of bot: String) {
        let isNew = chat.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.init(id: chat.id, bot: bot, title: isNew ? String(localized: "New session") : chat.title, active: Date(timeIntervalSince1970: Double(chat.active) / 1000))
        switch chat.doing {
        case .thinking: activity = .thinks
        case .writing: activity = .writes
        case .asks: activity = .needsYou
        case .nothing: break
        }
        guard let task = chat.task else { return }
        let needsPerson = chat.doing == .asks || task.state == .waiting && (task.why == "person" || task.why == "approval")
        state = switch task.state {
        case .queued: .queued
        case .running: needsPerson ? .needsYou : .running
        case .waiting: needsPerson ? .needsYou : .waiting
        case .done: .done
        case .partly: .partly
        case .failed: task.why != "before" ? .failed : task.can == true ? .ready : .blocked
        case .stopped: .stopped
        }
        if needsPerson { activity = .needsYou } else if task.state == .running, activity == .rests { activity = .works("") }
        goal = task.goal
        last = Written.plain(task.last ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        (used, most) = (task.used, task.most)
        switch (task.state, task.why) {
        case (.waiting, "others"), (.queued, "others"): waitsFor = .others
        case (.waiting, "person"): waitsFor = .answer
        case (.waiting, "limit") where task.most.map { task.used >= $0 } == true: waitsFor = .tokens
        case (.failed, "before") where task.can == true || task.needs != nil: waitsFor = .toBegin
        default: break
        }
        status = needsPerson && chat.doing == .asks ? .needsApproval : TaskStatus(state: task.state.rawValue, why: task.why, can: task.can)
        why = Self.why(task)
    }

    /// Nil where its state says enough.
    private static func why(_ task: Wire.Job) -> String? {
        switch (task.state, task.why) {
        case (.waiting, "limit") where task.most.map { task.used >= $0 } == true: String(localized: "It has used up the tokens that it may use.")
        case (.waiting, "limit"): String(localized: "The tasks that belong together have used up the tokens that they may use. In Fenir’s web app you can allow more.")
        case (.waiting, "model"): String(localized: "Its model can’t be used right now. It goes on by itself.")
        case (.waiting, "person"): String(localized: "It needs an answer from you. Write to it, and it goes on.")
        case (.waiting, "approval"): String(localized: "It asked something, and goes on when you answer.")
        case (.waiting, "others"), (.queued, "others"): String(localized: "It waits for other tasks.")
        case (.waiting, "stopped-twice"): String(localized: "Fenir stopped twice in the same step. Write to it, and it tries again.")
        case (.stopped, _): String(localized: "It goes on only if you write to it.")
        case (_, "before") where task.can == true: nil
        default: ended(task.state.rawValue, task.why)
        }
    }

    /// Why one ended as it did. Nil where nobody knows more than how.
    static func ended(_ state: String?, _ why: String?) -> String? {
        switch (state, why) {
        case ("partly", "unsaid"): String(localized: "It ended without saying whether all of it is done.")
        case (_, "before"): String(localized: "It never began, because another one that it needed wasn’t done.")
        case ("failed", "nothing"): String(localized: "It ended without anything to show for it.")
        default: nil
        }
    }
}
