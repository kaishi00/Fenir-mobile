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
    var activity = Activity.works("")
}

struct ComingUp: Identifiable, Equatable, Sendable {
    let id: String
    /// Above the first one of a day.
    var day: String?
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
    /// All tasks and sessions that are known, the one that was used last first.
    var besides: [Beside] = []
    /// Those of them that are open or need the person, as conversations.
    var conversationsBeside: [Conversation] = [] { didSet { if conversationsBeside.map(\.id) != oldValue.map(\.id) { conversationsChanged() } } }
    /// Nil in the example.
    @ObservationIgnored var besidesSource: (any Besides)?
    /// What the person set for each of their bots, by its chat. Nothing in the example.
    var owns: [Bot.ID: OwnBot] = [:]
    @ObservationIgnored var caring: (any Caring)?
    /// What Send does while a bot works.
    var usualWay = Sending.steer { didSet { if usualWay != oldValue { keepUsualWay(usualWay) } } }
    @ObservationIgnored var keepUsualWay: (Sending) -> Void = { _ in }
    /// Nil until someone has looked.
    var models: Wire.Models?
    /// What the person has of their own in Fenir besides their bots. Nil in the example.
    @ObservationIgnored var account: (any OwnAccount)?
    /// Where models come from, and how bots use the web. Nil in the example.
    @ObservationIgnored var providers: Providers?
    /// Reminders, scheduled tasks and what came of them. Nil in the example.
    @ObservationIgnored var schedules: Schedules?
    /// Counts for each thing that changed, here or elsewhere, and that is asked for only while someone looks at it.
    var changes: [String: Int] = [:]
    /// The codes of invitations that were made here, by the invitation. Fenir says each of them once.
    var codes: [String: String] = [:]
    /// Counts when something that a bot remembers changed, here or elsewhere.
    var memoryChanges = 0
    /// Of the example.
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
    /// Nil while nobody would understand what is said.
    var microphone: (any Microphone)? { didSet { if microphone !== oldValue { conversationsChanged() } } }
    /// Conversations for whose message box something that was said is being written out.
    var writesOut: Set<String> = []
    @ObservationIgnored var signOut: (() -> Void)?
    /// How many messages would be lost by that.
    @ObservationIgnored var unsent: () -> Int = { 0 }
    @ObservationIgnored var conversationsChanged: () -> Void = {}
    /// Words for the message box of a conversation.
    @ObservationIgnored var wrote: (_ words: String, _ conversation: String) -> Void = { _, _ in }
    /// Something went wrong that stands nowhere else.
    @ObservationIgnored var tell: (String) -> Void = { _ in }

    /// The names of the bots that wait for the person, in a chat or a task, also when what they ask isn't known yet.
    var needing: [String] {
        let chats = (conversations + conversationsBeside).filter { $0.waiting != nil }.map(\.bot.name)
        let tasks = goingOn.filter { $0.activity == .needsYou }.compactMap { task in conversations.first { $0.id == task.bot }?.bot.name }
        let plans = (schedules?.asks ?? []).compactMap { one in conversations.first { $0.bot.id == one.bot }?.bot.name }
        return (chats + tasks + plans).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    init(isExample: Bool = false, person: Person, conversations: [Conversation] = [], goingOn: [GoingOn] = [], comingUp: [ComingUp] = [], facts: [Bot.ID: BotFacts] = [:], microphone: (any Microphone)? = nil) {
        self.isExample = isExample
        self.person = person
        self.conversations = conversations
        self.goingOn = goingOn
        self.comingUp = comingUp
        self.facts = facts
        self.microphone = microphone
    }
}

/// Moves the pages. The model says what should be open, the stage gets it there.
@MainActor protocol Stage: AnyObject {
    func open(_ conversation: String?)
    /// The same from outside the app, over whatever is open.
    func show(_ conversation: String)
    func openSettings()
    /// One of the pages behind it, with Settings under it.
    func openSettings(at place: SettingsPlace)
    /// What comes up and what came of it, over whatever is open.
    func openPlan(at place: PlanPlace)
    func closeSettings()
    func dockChanged()
    func buzz(strong: Bool)
    /// Bots came or went.
    func conversationsChanged()
    /// `settings`: it can be changed in the app's place in the system's settings.
    func tell(_ text: String, settings: Bool)
    /// Opens the system's page for it.
    func pick(_ from: PickFrom, for conversation: String)
    /// The same for one picture or film. Hears nothing if none is picked.
    func pickPicture(_ from: PickFrom, _ picked: @escaping (_ get: @escaping () async -> Picked?) -> Void)
    /// A file that is on this phone now.
    func look(at file: URL, _ attached: Attached)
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
    /// How loud it has been, the last moment at the end. None where only words come.
    private(set) var levels: [Double] = []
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
    @ObservationIgnored private var recording: (any Recording)?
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
        household.wrote = { [weak self] in self?.add($0, to: $1) }
        household.tell = { [weak self] in self?.stage?.tell($0, settings: false) }
        offerWhatIsLeft()
    }

    /// The one that is open may be gone, on another device of this person.
    private func conversationsChanged() {
        if let current, conversation(current) == nil {
            if dictation?.conversation == current { endDictation() }
            stage?.open(wasUnder.flatMap(conversation)?.id)
        }
        stage?.conversationsChanged()
        openWanted()
        for conversation in conversations + household.conversationsBeside { conversation.isOpen = conversation.id == current }
        offerWhatIsLeft()
    }

    var canListen: Bool { household.microphone != nil }

    func conversation(_ id: String) -> Conversation? { conversations.first { $0.id == id } ?? household.conversationsBeside.first { $0.id == id } }
    /// The chat that a task or session belongs to, which is under it. Nil for a bot's own.
    func under(_ id: String?) -> String? { id.flatMap(conversation)?.beside?.bot }
    /// Where a task or session that goes while it is open leads back to.
    @ObservationIgnored private var wasUnder: String?
    /// Whose place the message box is in, also in a task.
    var currentBot: String? { under(current) ?? current }

    /// A task or a session, over its bot's chat.
    func openBeside(_ id: String) {
        // What a scheduled task did may not be known here yet.
        if household.besidesSource?.conversation(id) != nil { stage?.open(id) } else { openTapped(id) }
    }
    /// The chat of a notification that was tapped. One that isn't known here yet opens once it is, unless the person went elsewhere.
    func openTapped(_ id: String) {
        if conversation(id) == nil { _ = household.besidesSource?.conversation(id) }
        wanted = id
        openWanted()
        guard wanted != nil, let source = household.besidesSource else { return }
        Task {
            do {
                try await source.find(id)
                openWanted()
            } catch {
                guard wanted == id else { return }
                wanted = nil
                stage?.tell(error.inWords, settings: false)
            }
        }
    }
    @ObservationIgnored private var wanted: String?
    private func openWanted() {
        guard let id = wanted, conversation(id) != nil else { return }
        wanted = nil
        stage?.show(id)
    }
    /// Gives the new one, if the person is still where they asked for it.
    func begin(with bot: String) async -> String? {
        guard let source = household.besidesSource else { return nil }
        do {
            let id = try await source.begin(with: bot)
            return current == bot ? id : nil
        } catch {
            stage?.tell(error.inWords, settings: false)
            return nil
        }
    }
    var openConversation: Conversation? { current.flatMap(conversation) }
    /// Whose place the message box is in. At Home it keeps the last one, so that nothing jumps while it leaves.
    private(set) var lastOpen: String?

    nonisolated static let rowHeight: CGFloat = 72
    var composerHeight: CGFloat { max(44, fieldHeight) + 12 + attachedHeight }
    /// The row of what goes with the message, above the words.
    var attachedHeight: CGFloat = 0 { didSet { if attachedHeight != oldValue { stage?.dockChanged() } } }
    nonisolated static let attachedRow: CGFloat = 84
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
        wanted = nil
        wasUnder = under(id)
        if let id { lastOpen = id }
        choosing = false
        for conversation in conversations + household.conversationsBeside { conversation.isOpen = conversation.id == id }
    }

    func neighbor(_ step: Int) -> String? {
        // From a task one goes back first.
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
    /// What goes with it. One that can't go stays where it is.
    var attached: [Attached] { lastOpen.flatMap(conversation)?.attached ?? [] }
    func conversation(of file: Attached) -> Conversation? { (conversations + household.conversationsBeside).first { $0.attached.contains { $0.id == file.id } } }
    func pick(_ from: PickFrom) {
        if let current { stage?.pick(from, for: current) }
    }
    /// How many are being taken in.
    var takesIn: Int { lastOpen.flatMap { taking[$0] } ?? 0 }
    private var taking: [String: Int] = [:]
    var canSend: Bool {
        if takesIn > 0 { return false } // it would go without them
        return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attached.contains { if case .failed = $0.state { false } else { true } }
    }

    /// Gets all of a file and shows it.
    func look(at file: Attached, of conversation: Conversation) async {
        do {
            let here = try await conversation.whole(file)
            // Whoever went on meanwhile doesn't get it in front of something else.
            if current == conversation.id { stage?.look(at: here, file) }
        } catch is CancellationError {} catch {
            stage?.tell(error.inWords, settings: false)
        }
    }

    /// All that a command printed.
    func look(atOutputOf command: String, of conversation: Conversation) async {
        do {
            let here = try await conversation.output(of: command)
            if !Task.isCancelled, current == conversation.id { stage?.look(at: here, Attached(id: command, name: here.lastPathComponent, size: 0)) }
        } catch is CancellationError {} catch { if !Task.isCancelled { stage?.tell(error.inWords, settings: false) } }
    }

    /// `picked`: `count` files that come as soon as the system has them.
    func attach(count: Int, to id: String, _ picked: @escaping () async -> (files: [Picked], failed: Int)) {
        guard let conversation = conversation(id), count > 0 else { return }
        taking[id, default: 0] += count
        Task { [weak self] in
            let (files, missing) = await picked()
            var failed = await conversation.attach(files)
            self?.taking[id, default: 0] -= count
            if missing > 0 { failed.append(String(localized: "\(missing) of what you picked")) }
            if !failed.isEmpty { self?.stage?.tell(String(localized: "This couldn’t be added: \(failed.formatted(.list(type: .and)))."), settings: false) }
        }
    }

    /// `way`: another than usual, for this one.
    func send(_ way: Sending? = nil) {
        guard let conversation = openConversation, canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        drafts[conversation.id] = nil
        fieldHeight = 44
        stage?.buzz(strong: false)
        conversation.send(text, way: way ?? household.usualWay)
    }

    /// Puts words into the message box of a conversation, after what is already there.
    func edit(_ text: String, in id: String) {
        if current != id { stage?.open(id) }
        add(text, to: id)
        writeRequests += 1
    }
    /// The same for words that come back late. They don't pull the person out of where they went meanwhile.
    func giveBack(_ text: String, in id: String) {
        add(text, to: id)
        if current == id { writeRequests += 1 }
    }

    private func add(_ text: String, to id: String) {
        let before = drafts[id] ?? ""
        drafts[id] = before.isEmpty ? text : before + " " + text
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
        guard dictation == nil, let microphone = household.microphone, let conversation = conversation(id) else { return }
        guard microphone.isAllowed == true else { return ask(microphone) }
        dictation = Dictation(conversation: conversation.id, held: hold != nil, now: .now)
        talkingHold = hold
        talkedFrom = id
        stage?.buzz(strong: false)
        levels = []
        let recording = microphone.record(for: id), heard = recording.heard
        self.recording = recording
        hearing = Task { [weak self] in
            for await heard in heard {
                guard let self, !Task.isCancelled, self.dictation?.listens == true else { return }
                switch heard {
                case .word(let word): self.dictation?.hear(word)
                case .loud(let loud): self.levels = self.levels.suffix(Self.levelCount - 1) + [loud]
                case .something: if self.dictation?.hasSomething == false { self.dictation?.hearSomething() }
                case .cut: return self.lost()
                case .failed(let code): return self.lost(code)
                }
            }
            if !Task.isCancelled { self?.dictation?.fallSilent(now: .now) }
        }
    }

    nonisolated static let levelCount = 27

    /// Nothing is recorded by this touch. The system's question takes the screen, and the person starts again.
    private func ask(_ microphone: any Microphone) {
        let isNew = microphone.isAllowed == nil
        Task { [weak self] in
            if isNew, await microphone.ask() { return }
            self?.stage?.tell(String(localized: "Fenir may not use the microphone. You can allow it in Settings."), settings: true)
        }
    }

    /// The microphone is gone, and nobody did that.
    private func lost(_ code: Int? = nil) {
        let why = if let code { String(localized: "The microphone didn’t start (error \(String(code))).") } else { String(localized: "The microphone can’t be used right now. Another app may have it.") }
        interrupted { [weak self] in self?.stage?.tell(why, settings: false) }
    }

    /// What was said before the app broke off waits for the person, as if it had just been interrupted.
    private func offerWhatIsLeft() {
        guard dictation == nil, let left = household.microphone?.left().first(where: { conversation($0.spoken.chat) != nil }) else { return }
        recording = left.recording
        levels = []
        talkedFrom = left.spoken.chat
        dictation = Dictation(left: left.spoken)
    }

    /// The person lifted this finger. Only the one that started it sends.
    func lifted(_ hold: UUID) {
        ended(hold)
        guard hold == talkingHold else { return }
        let lift = dictation?.lift()
        if let recording, recording.isSound, let said = dictation, lift == .send || lift == .drop { return lifted(recording, said, sends: lift == .send) }
        switch lift {
        case .send: sendDictation()
        case .drop: endDictation()
        case .nothing, nil: break
        }
    }

    /// The system can have ended it just before the finger left, and word of that not be here yet. Then the lift sends
    /// nothing, and what was said waits for the person.
    private func lifted(_ recording: any Recording, _ said: Dictation, sends: Bool) {
        letGo()
        guard let conversation = conversation(said.conversation) else { return recording.drop() }
        // Its chat opens at once, also if what was said turns out to wait there.
        if sends, current != conversation.id { stage?.open(conversation.id) }
        let way = household.usualWay
        Task { [weak self] in
            let spoken = await recording.end()
            if recording.wasCut { if spoken != nil { recording.keep() } } else if sends, let spoken {
                self?.stage?.buzz(strong: false)
                conversation.say(spoken, way: way)
            } else { recording.drop() }
            self?.offerWhatIsLeft()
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

    /// Anything but the person's own lift or button. Never sends, and keeps whatever was recorded, however short.
    func interrupted(butNothingWasThere: @escaping @MainActor () -> Void = {}) {
        guard let now = dictation, now.listens || now.phase != .interrupted else { return }
        let sound = recording?.isSound == true ? recording : nil
        if dictation?.interrupt(now: .now, hasSound: sound != nil) == false {
            endDictation()
            return butNothingWasThere()
        }
        // The microphone goes back at once, and what was said is safe on the phone.
        guard let sound else { return }
        Task { [weak self] in
            guard await sound.end() == nil, let self, self.recording === sound else { return }
            self.endDictation()
            butNothingWasThere()
        }
    }

    func sendDictation() {
        guard let said = dictation else { return }
        if let recording, recording.isSound { return sendSound(recording, said) }
        endDictation()
        guard !said.words.isEmpty, let conversation = conversation(said.conversation) else { return }
        if current != conversation.id { stage?.open(conversation.id) }
        stage?.buzz(strong: false)
        conversation.send(said.text, spokenSeconds: max(1, Int((said.stopped ?? .now).timeIntervalSince(said.started))), way: household.usualWay)
    }

    /// What was said goes as it was, and its words come from the server.
    private func sendSound(_ recording: any Recording, _ said: Dictation) {
        letGo()
        guard let conversation = conversation(said.conversation) else { return recording.drop() }
        if current != conversation.id { stage?.open(conversation.id) }
        stage?.buzz(strong: false)
        let way = household.usualWay
        Task { [weak self] in
            if let spoken = await recording.end() { conversation.say(spoken, way: way) }
            self?.offerWhatIsLeft()
        }
    }

    func editDictation() {
        guard let said = dictation else { return }
        if let recording, recording.isSound {
            letGo()
            if current != said.conversation { stage?.open(said.conversation) }
            Task { [weak self] in
                if let spoken = await recording.end() { self?.conversation(said.conversation)?.writeOut(spoken) }
                self?.offerWhatIsLeft()
            }
            return
        }
        endDictation()
        edit(said.text, in: said.conversation)
    }

    /// Throws it away.
    func endDictation() {
        recording?.drop()
        letGo()
        offerWhatIsLeft()
    }

    private func letGo() {
        hearing?.cancel()
        hearing = nil
        recording = nil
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
