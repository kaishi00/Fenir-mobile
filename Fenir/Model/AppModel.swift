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

/// Everything the screens show. They take it from outside, so a server's can replace the made-up one.
@MainActor struct Household {
    var person: Person
    var conversations: [Conversation]
    var goingOn: [GoingOn]
    var comingUp: [ComingUp]
    /// What the microphone would hear, word by word.
    var hears: (_ conversation: String) -> AsyncStream<String>
}

/// Moves the pages. The model says what should be open, the stage gets it there.
@MainActor protocol Stage: AnyObject {
    func open(_ conversation: String?)
    func openSettings()
    func closeSettings()
    func dockChanged()
    func buzz(strong: Bool)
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
    @ObservationIgnored private var tapsWait = false

    init(household: Household) {
        self.household = household
    }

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

    func talk(to id: String, held: Bool) {
        guard dictation == nil, let conversation = conversation(id) else { return }
        dictation = Dictation(conversation: conversation.id, held: held, now: .now)
        talkedFrom = id
        if held { tapsWait = true }
        stage?.buzz(strong: false)
        let words = household.hears(id)
        hearing = Task { [weak self] in
            for await word in words {
                guard let self, !Task.isCancelled, self.dictation?.listens == true else { return }
                self.dictation?.hear(word)
            }
            if !Task.isCancelled { self?.dictation?.fallSilent(now: .now) }
        }
    }

    /// The finger that started it was lifted by the person.
    func lifted() {
        letTapsThrough()
        switch dictation?.lift() {
        case .send: sendDictation()
        case .drop: endDictation()
        case .nothing, nil: break
        }
    }

    func slidUp() {
        guard dictation?.phase == .held else { return }
        dictation?.slideUp()
        stage?.buzz(strong: true)
    }

    /// Anything but the person's own lift or button. Never sends.
    func interrupted() {
        letTapsThrough()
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
    }

    private func letTapsThrough() {
        guard tapsWait else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            self?.tapsWait = false
        }
    }
}
