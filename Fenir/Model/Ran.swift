import Foundation

/// A command that a bot ran for an answer: what, how it went, and what it printed.
struct Ran: Equatable, Identifiable, Sendable {
    enum State: Equatable, Sendable {
        case waiting, running, stopped, refused
        case ended(Int)
        /// Nobody knows how it ended, or whether it did what it was for.
        case unknown
        /// Only a newer app knows what that means.
        case other
    }
    /// Of a long one there is only the beginning and the end here.
    struct Output: Equatable, Sendable {
        var head: String
        var tail: String
        /// Of all of it.
        var bytes: Int
        var left: Int { max(0, bytes - head.utf8.count - tail.utf8.count) }
    }
    /// Where all of a long one is.
    enum Rest: Equatable, Sendable { case saved, lost }

    let id: String
    /// Nil once it was forgotten.
    var text: String?
    var state: State
    /// Another computer than Fenir's own.
    var machine: String?
    /// Nil where the server doesn't say.
    var isBoxed: Bool?
    var sites: [String] = []
    var anySite = false
    var why: String?
    var output: Output?
    var rest: Rest?
    /// It is to stop on a computer that hasn't said yet that it did.
    var isStopping = false
    /// The person asked for it, and the answer is on its way.
    var isAsked = false
    var problem: String?

    var isOver: Bool { state != .waiting && state != .running && state != .other }
    var canStop: Bool { state == .waiting || state == .running }

    /// Its first line, where there is room for one.
    var short: String {
        guard let text else { return String(localized: "This command was forgotten.") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
    }

    var words: String {
        if let machine {
            return switch state {
            case .waiting: String(localized: "Waits to run on \(machine)")
            case .running: String(localized: "Running on \(machine)")
            case .ended(0): String(localized: "Ran on \(machine)")
            case .ended(let code): String(localized: "Ended with error \(code.formatted(.number.grouping(.never))) on \(machine)")
            case .stopped: String(localized: "Stopped on \(machine)")
            case .refused: String(localized: "Didn’t run on \(machine)")
            case .unknown: String(localized: "Nobody knows how it ended on \(machine)")
            case .other: String(localized: "A newer app can say how it is")
            }
        }
        return switch state {
        case .waiting: String(localized: "Waits to run")
        case .running: String(localized: .commandRunning)
        case .ended(0): String(localized: .commandRan)
        case .ended(let code): String(localized: "Ended with error \(code.formatted(.number.grouping(.never)))")
        case .stopped: String(localized: .commandStopped)
        case .refused: String(localized: "Didn’t run")
        case .unknown: String(localized: "Nobody knows how it ended")
        case .other: String(localized: "A newer app can say how it is")
        }
    }

    /// What it could do. Nil for one that didn't run.
    var could: String? {
        guard state != .refused else { return nil }
        if let machine { return String(localized: "On \(machine), with all that the account there can do.") }
        guard let isBoxed else { return nil }
        guard isBoxed else { return String(localized: "With all that your own account on that computer can do.") }
        let all = (anySite ? [String(localized: "any public site")] : []) + sites
        guard !all.isEmpty else { return String(localized: "In a box. It could change only this chat’s folder, and reach no site.") }
        return String(localized: "In a box. It could change only this chat’s folder, and reach \(all.formatted(.list(type: .and))).")
    }

    /// What is missing between the beginning and the end of a long one.
    var gap: String? {
        guard let output, output.left > 0 else { return nil }
        let size = Int64(output.left).formatted(.byteCount(style: .file))
        return switch rest {
        case .saved: String(localized: "… \(size) more, which is in the whole output …")
        case .lost: String(localized: "… \(size) more, which wasn’t kept …")
        // An older server doesn't say what became of it.
        case nil where isOver: String(localized: "… \(size) more, which isn’t here …")
        case nil: String(localized: "… \(size) more, which is still on its way …")
        }
    }
    /// Only what it printed itself, to be copied.
    var copied: String { output.map { $0.head + (gap == nil || $0.tail.isEmpty || $0.head.hasSuffix("\n") ? "" : "\n") + $0.tail } ?? "" }
    /// What it printed, with what is missing said where it is missing.
    var printed: String? {
        guard let output, output.bytes > 0 else { return nil }
        return gap.map { "\(output.head)\n\($0)\n\(output.tail)" } ?? output.head + output.tail
    }
    /// Why there is nothing to read.
    var silence: String? {
        guard printed == nil, isOver, state != .refused else { return nil }
        if rest == .lost { return String(localized: "What it printed isn’t kept anymore.") }
        return state == .unknown ? nil : String(localized: "It printed nothing.")
    }
}

extension Answer {
    /// What was done for it leads to its commands.
    var leadsToCommands: Bool { !commands.isEmpty && workInShort != nil }

    /// Those that stand under it. What goes on is there and can be stopped, and what didn't simply end. The others are behind
    /// the line above it. While the bot works the last one stays, so that quick ones don't come and go.
    var commandsBelow: [Ran] {
        let isWorking = state != .done
        guard isWorking || leadsToCommands else { return commands }
        let last = isWorking && !commands.contains { !$0.isOver } ? commands.last?.id : nil
        return commands.filter { command in
            switch command.state {
            case .ended, .stopped: command.id == last
            default: true
            }
        }
    }
}

/// Commands as they stand under an answer.
struct RanBelow: Equatable, Sendable {
    /// That many of those that are over show at once. What goes on always does.
    static let most = 3
    var shown: [Ran]
    /// How many more there are, one press away.
    var more: Int

    init?(_ answer: Answer) {
        let all = answer.commandsBelow
        guard !all.isEmpty else { return nil }
        let last = Set(all.filter(\.isOver).suffix(Self.most).map(\.id))
        shown = all.filter { !$0.isOver || last.contains($0.id) }
        more = all.count - shown.count
    }
}
