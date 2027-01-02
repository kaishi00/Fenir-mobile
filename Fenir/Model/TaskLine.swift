import Foundation

/// A task in the chat that it belongs to: its name, and how it is. What it did and what it reports stay in the task.
struct TaskLine: Equatable, Sendable {
    /// Its chat. Nil once it was deleted.
    var task: String?
    var title: String
    var status: TaskStatus?
    /// What the person has to know of it at once, such as what it asks them or why it failed.
    var text = ""
    /// What came of a scheduled task, which the person wants to read here.
    var report = ""
    /// Those that it made.
    var files: [Attached] = []

    /// More than so many are one line, which opens to all of them.
    static let most = 3

    /// How many of them are how, such as "8 completed, 3 running".
    static func counts(_ all: [TaskLine]) -> String {
        func n(_ which: TaskStatus...) -> Int { all.count { line in line.status.map(which.contains) ?? false } }
        let needs = all.count { $0.status?.needsPerson == true }
        var parts: [String] = []
        if needs > 0 { parts.append(String(localized: "\(needs) need you")) }
        if n(.done) > 0 { parts.append(String(localized: "\(n(.done)) completed")) }
        if n(.partly) > 0 { parts.append(String(localized: "\(n(.partly)) partly completed")) }
        if n(.failed) > 0 { parts.append(String(localized: "\(n(.failed)) failed")) }
        if n(.blocked) > 0 { parts.append(String(localized: "\(n(.blocked)) blocked")) }
        if n(.ready) > 0 { parts.append(String(localized: "\(n(.ready)) ready to start")) }
        if n(.stopped) > 0 { parts.append(String(localized: "\(n(.stopped)) stopped")) }
        if n(.running) > 0 { parts.append(String(localized: "\(n(.running)) running")) }
        let waits = n(.queued, .waiting, .waitsForModel, .waitsForOthers)
        if waits > 0 { parts.append(String(localized: "\(waits) waiting")) }
        return parts.formatted(.list(type: .and, width: .narrow))
    }
}

/// How a task is, in a word or two that stand beside its name.
enum TaskStatus: Equatable, Sendable {
    case queued, running, waiting, waitsForModel, waitsForOthers, outOfTokens, needsApproval, needsYou, done, partly, failed, stopped
    /// It never began, since something that it needed wasn't done. `ready`: now that is.
    case blocked, ready

    var needsPerson: Bool { [.outOfTokens, .needsApproval, .needsYou].contains(self) }

    var words: String {
        switch self {
        case .queued: String(localized: .taskQueued)
        case .running: String(localized: .taskRunning)
        case .waiting: String(localized: .taskWaits)
        case .waitsForModel: String(localized: "Waiting for the model")
        case .waitsForOthers: String(localized: "Waiting for other tasks")
        case .outOfTokens: String(localized: "Out of tokens")
        case .needsApproval: String(localized: "Needs approval")
        case .needsYou: String(localized: "Needs you")
        case .done: String(localized: .taskCompleted)
        case .partly: String(localized: "Partly completed")
        case .failed: String(localized: .taskFailed)
        case .stopped: String(localized: .taskStopped)
        case .blocked: String(localized: .taskBlocked)
        case .ready: String(localized: "Ready to start")
        }
    }
}
