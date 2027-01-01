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
    /// Enough was said to keep it.
    private(set) var hasSomething = false

    init(conversation: String, held: Bool, now: Date) {
        self.conversation = conversation
        started = now
        phase = held ? .held : .open
    }

    /// One that is still on the phone from before. It waits, unsent, like any that was interrupted.
    init(left spoken: Spoken) {
        conversation = spoken.chat
        started = Date(timeIntervalSince1970: Double(spoken.started) / 1000)
        stopped = started.addingTimeInterval(spoken.seconds ?? 0)
        phase = .interrupted
        hasSomething = true
    }

    var text: String { words.joined(separator: " ") }
    var listens: Bool { stopped == nil }

    mutating func hear(_ word: String) {
        if listens {
            words.append(word)
            hasSomething = true
        }
    }

    mutating func hearSomething() {
        if listens { hasSomething = true }
    }

    /// Everything was said. The words stay until the person decides.
    mutating func fallSilent(now: Date) {
        if stopped == nil { stopped = now }
    }

    /// The person lifted the finger that started it.
    func lift() -> Lift {
        guard phase == .held else { return .nothing }
        return hasSomething ? .send : .drop
    }

    mutating func slideUp() {
        if phase == .held { phase = .open }
    }

    /// A phone call, a canceled gesture, a second finger, the lock button, another app: nothing is ever sent.
    /// Returns false when nothing was said, so there is nothing to keep. `hasSound`: it was recorded, however short.
    mutating func interrupt(now: Date, hasSound: Bool = false) -> Bool {
        if !hasSomething, !hasSound { return false }
        phase = .interrupted
        fallSilent(now: now)
        return true
    }
}
