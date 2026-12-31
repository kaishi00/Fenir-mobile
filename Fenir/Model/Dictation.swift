import Foundation

/// Something being said to a bot, from the first moment until it is sent, kept as text or thrown away.
///
/// Two rules hold here, whatever is on screen:
/// only the person lifting the finger that started it sends it, or pressing Send, and
/// it belongs to the conversation it was started in until it ends.
struct Dictation: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case held        // the finger is down. Lifting it sends
        case open        // goes on without the finger, with Cancel, Edit and Send
        case interrupted // something else ended it. It waits, unsent, for the person
    }

    enum Lift: Equatable { case send, drop, nothing }

    let conversation: String
    let started: Date
    private(set) var phase: Phase
    private(set) var words: [String] = []
    private(set) var stopped: Date?

    init(conversation: String, held: Bool, now: Date) {
        self.conversation = conversation
        started = now
        phase = held ? .held : .open
    }

    var text: String { words.joined(separator: " ") }
    var listens: Bool { stopped == nil }

    mutating func hear(_ word: String) {
        if listens { words.append(word) }
    }

    /// Everything was said. The words stay until the person decides.
    mutating func fallSilent(now: Date) {
        if stopped == nil { stopped = now }
    }

    /// The person lifted the finger that started it.
    func lift() -> Lift {
        guard phase == .held else { return .nothing }
        return words.isEmpty ? .drop : .send
    }

    mutating func slideUp() {
        if phase == .held { phase = .open }
    }

    /// A phone call, a canceled gesture, a second finger, the lock button, another app: nothing is ever sent.
    /// Returns false when nothing was said, so there is nothing to keep.
    mutating func interrupt(now: Date) -> Bool {
        if words.isEmpty { return false }
        phase = .interrupted
        fallSilent(now: now)
        return true
    }
}
