import Foundation

/// One person's Fenir on this phone: what is known of it, kept current for as long as they are signed in.
///
/// Everything shown comes from `known` and never straight from an answer, so a slow or lost connection changes how new it
/// is and not whether it is there.
@MainActor final class Live {
    struct Line: Equatable, Sendable {
        var on = false
        /// It has been gone for long enough to say so.
        var told = false
    }

    enum Change: Equatable {
        /// Bots, chats or what is unsent.
        case lists
        case messages(chat: String)
        case line
    }

    /// How long it waits for what. Tests are faster.
    struct Pace: Sendable {
        var connect: [Duration] = [.milliseconds(300), .seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(30)]
        var send: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(10), .seconds(30)]
        var load: [Duration] = [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(30)]
        /// A drop that is over by then is never mentioned.
        var quiet = Duration.seconds(3)
        var save = Duration.seconds(1)
        /// Several updates are one drawing.
        var draw = Duration.milliseconds(16)
        /// A phone that slept doesn't know that its connection is dead. The server says something every 20 seconds.
        var fresh = Duration.seconds(25)
    }

    let me: Wire.Me
    private(set) var known: Known
    private(set) var line = Line()
    /// Whether what wasn't sent could be saved. If not, it is only here.
    private(set) var unsentKept = true
    /// Chats whose messages are on their way.
    private(set) var loading: Set<String> = []
    /// Chats that aren't there, or are someone else's. Nobody says which.
    private(set) var missing: Set<String> = []
    /// Called with each change, once it is in `known`.
    var changed: (Change) -> Void = { _ in }
    /// The server says that this phone isn't signed in any more.
    var signedOut: () -> Void = {}

    private let asker: Asker
    private let saves: Saves
    private let pace: Pace
    private var begun = false
    private var over = false
    private var connecting: Task<Void, Never>?
    private var listening: Task<Bool, Never>?
    private var waits: [UUID: Task<Void, any Error>] = [:]
    private var tries = 0
    private var lastHeard = ContinuousClock.now
    private var telling: Task<Void, Never>?
    private var arrived: [UpdateReader.One] = []
    private var drawing: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var unsaved: Set<String> = []
    private var running: [String: Task<Void, Never>] = [:]
    private var retry: Task<Void, Never>?
    private var loadTries = 0
    private var missed: Set<String> = []
    private var sending: Set<String> = []
    private var tellingRead: Set<String> = []
    private var unreadable: Set<String> = []
    /// What was written before the app was opened waits until the server is there.
    private let opened = Live.now()

    /// `known`: what was read of it already.
    init(me: Wire.Me, asker: Asker, saves: Saves, known: Known? = nil, pace: Pace = Pace()) {
        self.me = me
        self.asker = asker
        self.saves = saves
        self.pace = pace
        self.known = known ?? saves.read()
    }

    static func now() -> Int { Int(Date.now.timeIntervalSince1970 * 1000) }
    static func newID() -> String { UUID().uuidString.lowercased() }

    func begin() {
        guard connecting == nil, !over else { return }
        connecting = Task { [weak self, saves] in
            // Nothing is asked before all that is saved is here, or what comes would leave a hole.
            guard let from = self?.known else { return }
            let whole = await saves.readRest(of: from)
            guard let self, !self.over else { return }
            self.ready(with: whole)
            while !Task.isCancelled, let wait = await self.connectOnce() { await self.pause(wait) }
        }
    }

    private func ready(with whole: Known) {
        // Only what the person did can have changed meanwhile.
        (known.state, known.older) = (whole.state, whole.older)
        for chat in known.state.messages.keys.sorted() { changed(.messages(chat: chat)) }
        begun = true
        lost()
        goOn()
        for chat in onScreen { loadMessages(chat) }
    }

    /// Nobody gets anything of this person any more, whatever is still on its way.
    /// `forget`: also nothing of theirs stays on the phone. Otherwise `kept` hears whether what wasn't sent is saved.
    func end(forget: Bool, then kept: @escaping @Sendable (Bool) -> Void = { _ in }) {
        over = true
        for task in [connecting, telling, drawing, saving, retry] { task?.cancel() }
        listening?.cancel()
        for task in running.values { task.cancel() }
        for wait in waits.values { wait.cancel() }
        changed = { _ in }
        signedOut = {}
        // Once more in any case: whether the last time worked may not be known yet.
        if forget { saves.clear() } else { saves.write(unsent: known.unsent, then: kept) }
        known = Known()
    }

    // MARK: Staying current

    /// Until the connection ends. Gives how long to wait before the next one, and nothing if there is none to be.
    private func connectOnce() async -> Duration? {
        let place = known.place.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }
        let pieces = asker.way.listen("/v1/updates" + (place.map { "?after=\($0)" } ?? ""), headers: asker.headers)
        lastHeard = .now
        let task = Task { [weak self] in
            var reader = UpdateReader(), good = false, no = Data()
            do {
                for try await piece in pieces {
                    guard let self, !Task.isCancelled else { return good }
                    self.lastHeard = .now
                    switch piece {
                    case .began(let status, let type):
                        good = status == 200 && type.hasPrefix("text/event-stream")
                        if good { self.connected() } else if status != 401 { return false }
                    case .bytes(let bytes):
                        if good { self.take(reader.read(bytes)) } else { no.append(bytes) }
                    }
                }
            } catch {}
            // Something between the phone and Fenir may say 401 too, and then the session hasn't ended.
            if !good, !Task.isCancelled, (try? JSONDecoder().decode(No.self, from: no)) != nil { self?.signedOut() }
            return good
        }
        listening = task
        let good = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if over { return nil }
        lost()
        tries = good ? 0 : tries + 1
        return pace.connect[min(tries, pace.connect.count - 1)] * Double.random(in: 0.8...1.2)
    }

    private func connected() {
        telling?.cancel()
        telling = nil
        set(Line(on: true))
        loadTries = 0
        for wait in waits.values { wait.cancel() }
        goOn()
        // What didn't come while there was no connection.
        for chat in missed { loadMessages(chat) }
        if known.listed == false, known.place != nil { loadLists() }
    }

    private func lost() {
        if line.on { set(Line()) }
        guard telling == nil, !line.told else { return }
        telling = Task { [weak self, pace] in
            try? await Task.sleep(for: pace.quiet)
            guard !Task.isCancelled else { return }
            self?.set(Line(on: false, told: true))
        }
    }

    private func set(_ now: Line) {
        guard !over, now != line else { return }
        line = now
        changed(.line)
    }

    /// Someone is here, or the network is back. That is worth a try at once.
    func nudge() {
        tries = 0
        loadTries = 0
        if !line.on { for wait in waits.values { wait.cancel() } } else if ContinuousClock.now - lastHeard > pace.fresh { listening?.cancel() }
    }

    /// Until then, or until someone is back or the connection is.
    private func pause(_ time: Duration) async {
        let id = UUID(), wait = Task { try await Task.sleep(for: time) }
        waits[id] = wait
        _ = try? await withTaskCancellationHandler { try await wait.value } onCancel: { wait.cancel() }
        waits[id] = nil
    }

    private func take(_ updates: [UpdateReader.One]) {
        if updates.isEmpty || over { return }
        arrived += updates
        guard drawing == nil else { return }
        drawing = Task { [weak self, pace] in
            try? await Task.sleep(for: pace.draw)
            guard !Task.isCancelled else { return }
            self?.drawing = nil
            self?.flush()
        }
    }

    private func flush() {
        let some = arrived
        arrived = []
        var lists = false
        change {
            for one in some {
                $0.state.apply(one.update)
                $0.place = one.place ?? $0.place
                switch one.update {
                case .start, .farBehind:
                    $0.listed = false
                    lists = true
                case .startOver:
                    $0.listed = false
                    $0.older = [:]
                    lists = true
                case .message(let message): $0.unsent.removeAll { $0.id == message.id }
                case .chat(let chat): $0.unsent.removeAll { unsent in chat.waiting?.contains { $0.id == unsent.id } == true }
                case .gone(let chat): $0.reads[chat] = nil
                default: break
                }
            }
        }
        if lists { loadLists() }
        for chat in onScreen where !missed.contains(chat) { loadMessages(chat) }
    }

    /// The only place where `known` changes. It says what did, and saves it.
    private func change(_ f: (inout Known) -> Void) {
        guard !over else { return }
        let before = known
        f(&known)
        if known == before { return }
        if known.unsent != before.unsent {
            saves.write(unsent: known.unsent) { kept in
                Task { @MainActor [weak self] in
                    guard let self, self.unsentKept != kept else { return }
                    self.unsentKept = kept
                    self.changed(.lists)
                }
            }
        }
        let chats = Set(before.state.messages.keys).union(known.state.messages.keys).filter { before.state.messages[$0] != known.state.messages[$0] }
        unsaved.formUnion(chats)
        save()
        if known.state.bots != before.state.bots || known.state.chats != before.state.chats || known.unsent != before.unsent || known.reads != before.reads || known.listed != before.listed { changed(.lists) }
        let unsentIn = known.unsent == before.unsent ? [] : Set((known.unsent + before.unsent).map(\.chat))
        for chat in chats.union(unsentIn).sorted() { changed(.messages(chat: chat)) }
    }

    // MARK: Saving

    private func save() {
        guard saving == nil else { return }
        saving = Task { [weak self, pace] in
            try? await Task.sleep(for: pace.save)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Also when the app leaves the screen, since iOS may end it there.
    func saveNow() {
        guard !over, saving != nil || !unsaved.isEmpty else { return }
        saving?.cancel()
        saving = nil
        let some = unsaved
        unsaved = []
        saves.write(known, changed: some) { Task { @MainActor [weak self] in self?.unsaved.formUnion(some) } }
    }

    func saveAndWait() {
        saveNow()
        saves.finish()
    }

    // MARK: Loading

    /// The chats that are shown. Their messages are kept whole.
    var onScreen: Set<String> = [] { didSet { for chat in onScreen.subtracting(oldValue) { loadMessages(chat) } } }

    /// The same thing is asked for once at a time. What failed is tried again while the connection stands.
    private func once(_ what: String, _ f: @escaping @MainActor () async throws -> Void) {
        guard !over, running[what] == nil else { return }
        running[what] = Task { [weak self] in
            do { try await f() } catch is CancellationError {} catch {
                self?.failed(error)
            }
            self?.running[what] = nil
        }
    }

    private func failed(_ error: any Error) {
        if over { return }
        if (error as? Refused)?.status == 401 { return signedOut() }
        retry?.cancel()
        let wait = max(pace.load[min(loadTries, pace.load.count - 1)], .seconds((error as? Refused)?.wait ?? 0))
        loadTries += 1
        retry = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.line.on else { return } // without a connection it waits for that
            if !self.known.listed { self.loadLists() }
            for chat in self.missed { self.loadMessages(chat) }
        }
    }

    private func loadLists() {
        once("lists") { [weak self, asker] in
            // One that is new since then isn't in the answer.
            let knew = Set(self?.known.state.bots.keys.map { $0 } ?? [])
            async let bots = asker.ask(Wire.Bots.self, "GET", "/v1/bots")
            async let chats = asker.ask(Wire.Chats.self, "GET", "/v1/chats")
            let (some, page) = try await (bots.bots, chats)
            guard let self, !self.over else { return }
            var wentOn: [String] = []
            self.change { known in
                let has = Set(page.chats.map(\.id))
                let oldest = page.next == nil ? 0 : page.chats.filter { $0.kind == .session }.map(\.active).min() ?? 0
                // After a time without a connection, what else was known may have gone. It comes back with its own page.
                known.state.keepChats { chat in
                    chat.kind == .task || has.contains(chat.id) || self.onScreen.contains(chat.id) || (page.next != nil && chat.active < oldest) || known.unsent.contains { $0.chat == chat.id }
                }
                known.state.drop(bots: knew.subtracting(some.map(\.id)))
                for bot in some { known.state.apply(.bot(bot)) }
                for chat in page.chats {
                    known.state.apply(.chat(chat))
                    // Messages can have come before the server began to say what changes. Whatever happens in a chat also changes the chat.
                    if let all = known.state.messages[chat.id], !known.state.reload.contains(chat.id), all.allSatisfy({ $0.n < chat.n }) { wentOn.append(chat.id) }
                }
                for chat in wentOn { known.state.loadAgain(chat, hole: true) }
                known.next = page.next
                known.listed = true
            }
            self.loadTries = 0
            self.dropPictures()
            for chat in self.onScreen { self.loadMessages(chat) }
        }
    }

    private func isStale(_ chat: String) -> Bool { known.older[chat] == nil || known.state.reload.contains(chat) }

    /// Loads the latest messages of a chat, unless they are here and current.
    func loadMessages(_ chat: String) {
        guard begun, isStale(chat), !missing.contains(chat) else { return }
        once("messages \(chat)") { [weak self, asker] in
            self?.loading.insert(chat)
            self?.changed(.messages(chat: chat))
            defer {
                self?.loading.remove(chat)
                self?.changed(.messages(chat: chat))
            }
            do {
                let page = try await asker.ask(Wire.Messages.self, "GET", "/v1/chats/\(chat)/messages")
                guard let self, !self.over else { return }
                self.missed.remove(chat)
                self.change {
                    // Older ones that are here already stay if there is no hole before these, and so does where they end.
                    let whole = $0.older[chat] != nil && !$0.state.old.contains(chat)
                    $0.state.loaded(page.messages, of: chat, latest: true)
                    if !whole { $0.older[chat] = page.next ?? "" }
                }
            } catch let no as Refused where no.status == 404 {
                self?.isGone(chat)
            } catch {
                self?.missed.insert(chat)
                throw error
            }
        }
    }

    func hasOlder(_ chat: String) -> Bool { known.older[chat]?.isEmpty == false }

    func loadOlder(_ chat: String) {
        guard let before = known.older[chat], !before.isEmpty else { return }
        once("older \(chat)") { [weak self, asker] in
            do {
                let page = try await asker.ask(Wire.Messages.self, "GET", "/v1/chats/\(chat)/messages?before=\(before)")
                guard let self, !self.over, self.known.older[chat] == before else { return }
                self.change {
                    $0.state.loaded(page.messages, of: chat, latest: false)
                    $0.older[chat] = page.next ?? ""
                }
            } catch let no as Refused where no.status == 404 {
                // Either the chat is gone, or only the message that was asked from. The latest ones tell.
                self?.change { $0.state.loadAgain(chat, hole: true) }
                self?.loadMessages(chat)
            }
        }
    }

    private func isGone(_ chat: String) {
        missing.insert(chat)
        missed.remove(chat)
        change {
            $0.state.apply(.gone(chat: chat)) // and nothing of it stays
            $0.reads[chat] = nil
            $0.older[chat] = nil
        }
    }

    /// A bot's own picture, standing still. One ID is always the same picture, so the saved one counts.
    func picture(_ id: String, of bot: String) async -> Data? {
        if let saved = await saves.picture(id) { return saved }
        func part(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
        guard let heard = try? await asker.way.ask("GET", "/v1/bots/\(part(bot))/picture/\(part(id))", headers: asker.headers, body: nil, within: 60), heard.status == 200, !over else { return nil }
        saves.write(picture: id, heard.body)
        return heard.body
    }

    /// Pictures of bots that are gone, or have another one now.
    private func dropPictures() { saves.keepPictures(Set(known.state.bots.values.compactMap(\.picture?.id))) }

    // MARK: Sending

    /// How long a message may take, in milliseconds, before its chat says that it isn't there yet.
    nonisolated static let soon = 1000

    /// It is in the chat at once, and goes out again with the same ID until the server has said what became of it. So it
    /// is never lost and never there twice. `interrupts`: the answer that it ends.
    @discardableResult func send(_ text: String, to chat: String, interrupts: String? = nil) -> String {
        let one = Unsent(id: Self.newID(), chat: chat, text: text, created: Self.now(), interrupts: interrupts)
        change { $0.unsent.append(one) }
        sendAll(in: chat)
        // Only then does it say that it is still on its way.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.soon + 50))
            if let self, !self.over, self.known.unsent.contains(where: { $0.id == one.id }) { self.changed(.messages(chat: chat)) }
        }
        return one.id
    }

    func tryAgain(_ id: String) {
        guard let one = known.unsent.first(where: { $0.id == id && $0.how == .refused }) else { return }
        mark(id, .waiting)
        sendAll(in: one.chat)
    }

    /// Out of the chat. Gives its words, but not those of one that may have arrived.
    func takeBack(_ id: String) -> String? {
        guard let one = known.unsent.first(where: { $0.id == id && ($0.how == .refused || $0.how == .waiting) }) else { return nil }
        change { $0.unsent.removeAll { $0.id == id } }
        return one.text
    }

    private func goOn() {
        for chat in Set(known.unsent.map(\.chat)) { sendAll(in: chat) }
        if line.on { for chat in known.reads.keys { tellRead(chat) } }
    }

    private func mark(_ id: String, _ how: Unsent.How, why: String? = nil) {
        change { if let at = $0.unsent.firstIndex(where: { $0.id == id }) { ($0.unsent[at].how, $0.unsent[at].why) = (how, why) } }
    }

    /// One after the other in each chat, so they arrive in the order they were written. One that was refused waits for the
    /// person and holds up no other.
    private func sendAll(in chat: String) {
        guard begun, !over, sending.insert(chat).inserted else { return }
        Task {
            defer { sending.remove(chat) }
            var tries = 0
            while !over, let one = known.unsent.first(where: { $0.chat == chat && $0.how != .refused }) {
                // Not even tried without a connection, so it surely isn't there and can still be taken back.
                if one.how == .waiting, !line.on, line.told || one.created < opened {
                    await pause(.seconds(30))
                    continue
                }
                if one.how == .waiting { mark(one.id, .sending) }
                do {
                    struct What: Encodable { var id: String; var text: String; var zone: String; var how: String?; var answer: String? }
                    let what = What(id: one.id, text: one.text, zone: TimeZone.current.identifier, how: one.interrupts == nil ? nil : "interrupt", answer: one.interrupts)
                    let sent = try await asker.ask(Wire.Sent.self, "POST", "/v1/chats/\(chat)/messages", what)
                    change {
                        if let message = sent.message { $0.state.apply(.message(message)) }
                        if let chat = sent.chat { $0.state.apply(.chat(chat)) }
                        $0.unsent.removeAll { $0.id == one.id }
                    }
                    tries = 0
                } catch let no as Refused where no.status == 401 {
                    if one.how == .waiting { mark(one.id, .waiting) } // it stays for when they are back
                    return signedOut()
                } catch let no as Refused where no.status == 429 || no.status >= 500 {
                    await pause(max(.seconds(no.wait), pace.send[min(tries, pace.send.count - 1)]))
                    tries += 1
                } catch let no as Refused {
                    mark(one.id, .refused, why: no.why)
                } catch {
                    if over { return }
                    mark(one.id, .unsure)
                    await pause(pace.send[min(tries, pace.send.count - 1)])
                    tries += 1
                }
            }
        }
    }

    // MARK: What the person decides

    /// Ends an answer. What was written of it stays.
    func stop(_ message: String, in chat: String) async throws {
        try await asked { try await $0.ask(Wire.OneMessage.self, "POST", "/v1/chats/\(chat)/stop", ["message": message]) }
    }

    /// Asks for an answer again that broke off or never came. Only ever because someone pressed for it.
    func again(_ message: String, in chat: String) async throws {
        try await asked { try await $0.ask(Wire.OneMessage.self, "POST", "/v1/chats/\(chat)/again", ["message": message]) }
    }

    /// What it did comes with the updates, like everything else.
    func answer(_ approval: String, _ said: String) async throws {
        try await calling { _ = try await $0.ask(Anything.self, "POST", "/v1/approvals/\(approval)", ["answer": said]) }
    }

    private func asked(_ f: @escaping (Asker) async throws -> Wire.OneMessage) async throws {
        try await calling {
            let answer = try await f($0)
            self.change { $0.state.apply(.message(answer.message)) }
        }
    }
    private func calling(_ f: (Asker) async throws -> Void) async throws {
        do { try await f(asker) } catch let no as Refused where no.status == 401 {
            signedOut()
            throw no
        }
    }

    // MARK: Reading

    func readUpTo(_ chat: Wire.Chat) -> Int { max(chat.read ?? 0, known.reads[chat.id]?.created ?? 0) }
    func isUnread(_ chat: Wire.Chat) -> Bool { (chat.answered ?? 0) > readUpTo(chat) }

    /// The person has this answer in front of them. It is told once, so that their other devices know too.
    func read(_ message: Wire.Message) {
        guard let chat = known.state.chats[message.chat], message.from != .person, message.state != .writing, message.created > readUpTo(chat), !unreadable.contains(message.id) else { return }
        change { $0.reads[chat.id] = Read(message: message.id, created: message.created) }
        tellRead(chat.id)
    }

    private func tellRead(_ chat: String) {
        guard !over, tellingRead.insert(chat).inserted else { return }
        Task {
            defer { tellingRead.remove(chat) }
            var tries = 0
            while !over, let read = known.reads[chat] {
                do {
                    let answer = try await asker.ask(Wire.OneChat.self, "PUT", "/v1/chats/\(chat)/read", ["message": read.message])
                    change {
                        $0.state.apply(.chat(answer.chat))
                        $0.state.read(chat, upTo: read.created)
                        if $0.reads[chat] == read { $0.reads[chat] = nil }
                    }
                } catch let no as Refused where no.status < 500 && no.status != 429 {
                    if no.status == 401 { return signedOut() }
                    unreadable.insert(read.message) // the chat is gone, or the message
                    change { if $0.reads[chat] == read { $0.reads[chat] = nil } }
                } catch {
                    if !line.on { return } // it is told when the connection is back
                    await pause(pace.load[min(tries, pace.load.count - 1)])
                    tries += 1
                }
            }
        }
    }
}
