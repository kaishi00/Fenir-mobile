import Foundation
import Observation

struct Person: Equatable, Sendable {
    var name: String
    var role: String
    var initial: String { String(name.prefix(1)) }
}

struct GoingOn: Identifiable, Equatable, Sendable {
    let id: String
    var bot: String
    var name: String
    var state: String
}

struct ComingUp: Identifiable, Equatable, Sendable {
    let id: Int
    var when: String
    var what: String
}

/// What is behind a bot's name.
struct BotFacts: Equatable, Sendable {
    var model: String
    var memories = 0, tasks = 0, sessions = 0, files = 0
}

/// Everything the screens show. What fills it is a server, or the example.
@MainActor @Observable final class Household {
    /// Made up, to look around in.
    let isExample: Bool
    var person: Person
    var conversations: [Conversation] { didSet { if conversations.map(\.id) != oldValue.map(\.id) { conversationsChanged() } } }
    var goingOn: [GoingOn]
    var comingUp: [ComingUp]
    var facts: [Bot.ID: BotFacts]
    /// There has been no connection for long enough to say so.
    var isOffline = false
    /// The bots are on their way for the first time.
    var isLoading = false
    /// What was written can't be saved on this phone, so it is gone if the app ends before it is sent.
    var unsentIsOnlyHere = false
    /// Where this person's Fenir is, to show.
    var address: String?
    /// What the microphone hears, word by word. Nil while this app can't listen.
    @ObservationIgnored let hears: ((_ conversation: String) -> AsyncStream<String>)?
    @ObservationIgnored var signOut: (() -> Void)?
    /// How many messages would be lost by that.
    @ObservationIgnored var unsent: () -> Int = { 0 }
    @ObservationIgnored var conversationsChanged: () -> Void = {}

    init(isExample: Bool = false, person: Person, conversations: [Conversation] = [], goingOn: [GoingOn] = [], comingUp: [ComingUp] = [], facts: [Bot.ID: BotFacts] = [:], hears: ((_ conversation: String) -> AsyncStream<String>)? = nil) {
        self.isExample = isExample
        self.person = person
        self.conversations = conversations
        self.goingOn = goingOn
        self.comingUp = comingUp
        self.facts = facts
        self.hears = hears
    }
}

/// Moves the pages. The model says what should be open, the stage gets it there.
@MainActor protocol Stage: AnyObject {
    func open(_ conversation: String?)
    func openSettings()
    func closeSettings()
    func dockChanged()
    func buzz(strong: Bool)
    /// Bots came or went.
    func conversationsChanged()
}

@MainActor @Observable final class AppModel {
    let household: Household
    var conversations: [Conversation] { household.conversations }

    /// The conversation on screen, nil at Home.
    private(set) var current: String?
    /// The bots' faces are open above the message box.
    var choosing = false { didSet { if choosing != oldValue { stage?.dockChanged() } } }
    private(set) var drafts: [String: String] = [:]
    /// Counts up each time the message box should take the keyboard.
    private(set) var writeRequests = 0
    private(set) var dictation: Dictation?
    /// The bot whose face the finger is on, where the panel comes out of.
    private(set) var talkedFrom: String?

    // What the phone and the text field measure.
    var width: CGFloat = 393
    var safeTop: CGFloat = 59
    var isWriting = false
    var fieldHeight: CGFloat = 44 { didSet { if abs(fieldHeight - oldValue) > 0.5 { stage?.dockChanged() } } }
    var panelHeight: CGFloat = 0

    @ObservationIgnored weak var stage: (any Stage)?
    @ObservationIgnored private var hearing: Task<Void, Never>?
    /// How many fingers are on the glass.
    @ObservationIgnored var fingers = 0
    /// The holds whose finger is still down, and the one that a dictation belongs to.
    @ObservationIgnored private var holds: Set<UUID> = []
    @ObservationIgnored private var talkingHold: UUID?
    /// Until a moment after the finger is up. The button under it takes the release for a tap.
    @ObservationIgnored private var tapsWait = false

    init(household: Household) {
        self.household = household
        household.conversationsChanged = { [weak self] in self?.conversationsChanged() }
    }

    /// The one that is open may be gone, on another device of this person.
    private func conversationsChanged() {
        if let current, conversation(current) == nil {
            if dictation?.conversation == current { endDictation() }
            stage?.open(nil)
        }
        stage?.conversationsChanged()
        for conversation in conversations { conversation.isOpen = conversation.id == current }
    }

    var canListen: Bool { household.hears != nil }

    func conversation(_ id: String) -> Conversation? { conversations.first { $0.id == id } }
    var openConversation: Conversation? { current.flatMap(conversation) }
    /// Whose place the message box is in. At Home it keeps the last one, so that nothing jumps while it leaves.
    private(set) var lastOpen: String?

    nonisolated static let rowHeight: CGFloat = 72
    var composerHeight: CGFloat { max(44, fieldHeight) + 12 }
    var dockHeight: CGFloat { current == nil ? Self.rowHeight : composerHeight + (choosing ? Self.rowHeight - 8 : 0) }

    // MARK: Going somewhere

    func open(_ id: String?) {
        // A finger that held a face to talk isn't also a tap on it.
        if tapsWait { return }
        stage?.open(id)
    }

    /// The stage says where it is now going.
    func went(to id: String?) {
        current = id
        if let id { lastOpen = id }
        choosing = false
        for conversation in conversations { conversation.isOpen = conversation.id == id }
    }

    func neighbor(_ step: Int) -> String? {
        guard let at = conversations.firstIndex(where: { $0.id == current }), conversations.indices.contains(at + step) else { return nil }
        return conversations[at + step].id
    }

    func toggleChoosing() {
        if !tapsWait { choosing.toggle() }
    }

    // MARK: Writing

    func write(_ text: String) {
        if let current { drafts[current] = text }
    }

    var draft: String { lastOpen.flatMap { drafts[$0] } ?? "" }
    var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func send() {
        guard let conversation = openConversation, canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        drafts[conversation.id] = nil
        fieldHeight = 44
        stage?.buzz(strong: false)
        conversation.send(text)
    }

    /// Puts words into the message box of a conversation, after what is already there.
    func edit(_ text: String, in id: String) {
        if current != id { stage?.open(id) }
        let before = drafts[id] ?? ""
        drafts[id] = before.isEmpty ? text : before + " " + text
        writeRequests += 1
    }

    // MARK: Saying it

    /// A tap on the microphone. It goes on until a button ends it.
    func talk(to id: String) {
        if !tapsWait { listen(to: id, hold: nil) }
    }

    /// A finger has held a face or the microphone. It gets a name, because only this finger may send what is said now.
    /// With another finger on the glass nothing starts: nobody could tell which one means it.
    func held(_ id: String) -> UUID {
        let hold = UUID()
        // It is an ordinary tap then.
        guard canListen else { return hold }
        holds.insert(hold)
        tapsWait = true
        if fingers <= 1 { listen(to: id, hold: hold) }
        return hold
    }

    private func listen(to id: String, hold: UUID?) {
        guard dictation == nil, let hears = household.hears, let conversation = conversation(id) else { return }
        dictation = Dictation(conversation: conversation.id, held: hold != nil, now: .now)
        talkingHold = hold
        talkedFrom = id
        stage?.buzz(strong: false)
        let words = hears(id)
        hearing = Task { [weak self] in
            for await word in words {
                guard let self, !Task.isCancelled, self.dictation?.listens == true else { return }
                self.dictation?.hear(word)
            }
            if !Task.isCancelled { self?.dictation?.fallSilent(now: .now) }
        }
    }

    /// The person lifted this finger. Only the one that started it sends.
    func lifted(_ hold: UUID) {
        ended(hold)
        guard hold == talkingHold else { return }
        switch dictation?.lift() {
        case .send: sendDictation()
        case .drop: endDictation()
        case .nothing, nil: break
        }
    }

    func slidUp(_ hold: UUID) {
        guard hold == talkingHold, dictation?.phase == .held else { return }
        dictation?.slideUp()
        stage?.buzz(strong: true)
    }

    /// The system took this finger's touch away.
    func taken(_ hold: UUID) {
        ended(hold)
        if hold == talkingHold { interrupted() }
    }

    /// Anything but the person's own lift or button. Never sends.
    func interrupted() {
        if dictation?.interrupt(now: .now) == false { endDictation() }
    }

    func sendDictation() {
        guard let said = dictation else { return }
        endDictation()
        guard !said.words.isEmpty, let conversation = conversation(said.conversation) else { return }
        if current != conversation.id { stage?.open(conversation.id) }
        stage?.buzz(strong: false)
        conversation.send(said.text, spokenSeconds: max(1, Int((said.stopped ?? .now).timeIntervalSince(said.started))))
    }

    func editDictation() {
        guard let said = dictation else { return }
        endDictation()
        edit(said.text, in: said.conversation)
    }

    func endDictation() {
        hearing?.cancel()
        hearing = nil
        dictation = nil
        talkingHold = nil
    }

    private func ended(_ hold: UUID) {
        holds.remove(hold)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            if self?.holds.isEmpty == true { self?.tapsWait = false }
        }
    }
}
