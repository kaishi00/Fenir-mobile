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
        /// What is in its message box besides words.
        case box(chat: String)
        case line
        /// Something that isn't kept on this phone, as the server names it.
        case other(String)
        /// Something was written out for a message box.
        case wrote(words: String, chat: String)
        /// It couldn't be, so it is as if it had just been said.
        case notWritten(String, Spoken)
        /// A message was to be taken back, and was in its chat already.
        case tooLate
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
        /// How often it asks for words that someone waits for.
        var words = Duration.seconds(1)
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
    /// What the person just asked for with messages that wait for a bot, until it is done.
    var turning: [String: InQueue.Act] = [:]
    /// Called with each change, once it is in `known`.
    var changed: (Change) -> Void = { _ in }
    /// The server says that this phone isn't signed in any more.
    var signedOut: () -> Void = {}

    private let asker: Asker
    private let saves: Saves
    private let pace: Pace
    private var begun = false
    private(set) var over = false
    private var connecting: Task<Void, Never>?
    private var listening: Task<Bool, Never>?
    private var waits: [UUID: Task<Void, any Error>] = [:]
    private let resting = UUID()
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
    /// Files that the server knows of, and how much goes in one piece. Small at first, so that a break loses little.
    private var there: Set<String> = []
    private var piece = 128 * 1024
    private var uploading = false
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
    nonisolated static func newID() -> String { UUID().uuidString.lowercased() }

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
        saves.tidy(Outbox(unsent: known.unsent, uploads: known.uploads))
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
        if forget { saves.clear() } else { saves.write(Outbox(unsent: known.unsent, uploads: known.uploads), then: kept) }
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
        once("hearing") { [weak self, asker] in
            let hearing = try await asker.ask(Wire.Hearing.self, "GET", "/v1/hearing")
            self?.change { $0.hears = hearing.on }
        }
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
    private func pause(_ time: Duration, as id: UUID = UUID()) async {
        let wait = Task { try await Task.sleep(for: time) }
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
        for what in Set(some.compactMap { if case .changed(let what) = $0.update { what } else { nil } }).sorted() { changed(.other(what)) }
        for chat in onScreen where !missed.contains(chat) { loadMessages(chat) }
    }

    /// The only place where `known` changes. It says what did, and saves it.
    private func change(_ f: (inout Known) -> Void) {
        guard !over else { return }
        let before = known
        f(&known)
        if known == before { return }
        if known.unsent != before.unsent || known.uploads != before.uploads {
            saves.write(Outbox(unsent: known.unsent, uploads: known.uploads)) { kept in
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
        if known.state.bots != before.state.bots || known.state.chats != before.state.chats || known.unsent != before.unsent || known.reads != before.reads || known.listed != before.listed || known.hears != before.hears || known.uploads.map(\.id) != before.uploads.map(\.id) { changed(.lists) }
        let boxes = { (known: Known) in known.uploads.filter { $0.picked?.inBox == true || $0.smallOf != nil } }, (was, now) = (boxes(before), boxes(known))
        if was != now { for chat in Set((was + now).map(\.chat)).sorted() { changed(.box(chat: chat)) } }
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

    /// A bot's own picture, standing still or as it moves. One ID is always the same picture, so the saved one counts.
    func picture(_ id: String, of bot: String, moving: Bool = false) async -> Data? {
        let name = Self.saved(id, moving: moving)
        if let saved = await saves.picture(name) { return saved }
        guard let bot = Self.part(bot), let id = Self.part(id) else { return nil }
        let which = moving ? "?moving=true" : ""
        guard let heard = try? await asker.way.ask("GET", "/v1/bots/\(bot)/picture/\(id)\(which)", headers: asker.headers, body: nil, within: 60), heard.status == 200, !over else { return nil }
        // While it came, the bot can have got another one.
        if known.state.bots[bot].map({ $0.picture?.id == id }) ?? true { saves.write(picture: name, heard.body) }
        return heard.body
    }
    private static func saved(_ id: String, moving: Bool) -> String { moving ? "\(id) moving" : id }

    /// Gives a bot the person's own picture. Asked again with the same one, it is still given once.
    func give(_ picture: OwnPicture, to bot: String) async throws {
        guard let bot = Self.part(bot), let id = Self.part(picture.id), let color = picture.color.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw NoAnswer() }
        var answer: Wire.OneBot?
        // Larger than most of what goes out, so it has longer on a slow connection.
        try await calling { answer = try await $0.ask(Wire.OneBot.self, "PUT", "/v1/bots/\(bot)/picture?id=\(id)&still=\(picture.still.count)&color=\(color)", data: picture.still + (picture.moving ?? Data()), type: "application/octet-stream", within: 300) }
        guard let answer, !over else { throw CancellationError() }
        // It is here already, and doesn't have to come back.
        if let now = answer.bot.picture, now.id == picture.id {
            saves.write(picture: id, picture.still)
            if let moving = picture.moving { saves.write(picture: Self.saved(id, moving: true), moving) }
        }
        change { $0.state.apply(.bot(answer.bot)) }
        dropPictures()
    }
    /// It has a drawn face again. `id`: of this choice, the same for each try.
    func takePicture(from bot: String, id: String) async throws {
        guard let bot = Self.part(bot), let id = Self.part(id) else { throw NoAnswer() }
        let answer = try await ask(Wire.OneBot.self, "DELETE", "/v1/bots/\(bot)/picture?id=\(id)")
        change { $0.state.apply(.bot(answer.bot)) }
        dropPictures()
    }

    /// Pictures of bots that are gone, or have another one now.
    private func dropPictures() { saves.keepPictures(Set(known.state.bots.values.compactMap(\.picture?.id).flatMap { [Self.saved($0, moving: false), Self.saved($0, moving: true)] })) }

    // MARK: Sending

    /// How long a message may take, in milliseconds, before its chat says that it isn't there yet.
    nonisolated static let soon = 1000

    /// It is in the chat at once, and goes out again with the same ID until the server has said what became of it. So it
    /// is never lost and never there twice. `interrupts`: the answer that it ends. `queues`: it waits until the bot is done.
    @discardableResult func send(_ text: String, to chat: String, interrupts: String? = nil, queues: Bool = false) -> String? {
        // One that the server doesn't take stays in the message box and says why.
        let files = known.uploads.filter { $0.chat == chat && $0.picked?.inBox == true && $0.picked?.problem == nil }.map(\.id)
        if text.isEmpty, files.isEmpty { return nil }
        let one = Unsent(id: Self.newID(), chat: chat, text: text, created: Self.now(), interrupts: interrupts, queues: queues ? true : nil, files: files.isEmpty ? nil : files)
        change {
            $0.unsent.append(one)
            for at in $0.uploads.indices where files.contains($0.uploads[at].id) { $0.uploads[at].picked?.inBox = false }
        }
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
        change { for at in $0.uploads.indices where one.files?.contains($0.uploads[at].id) == true { $0.uploads[at].picked?.problem = nil } }
        mark(id, .waiting)
        sendAll(in: one.chat)
        uploadAll()
    }

    /// Out of the chat. Gives its words, but not those of one that may have arrived.
    func takeBack(_ id: String) -> String? {
        guard let one = known.unsent.first(where: { $0.id == id && ($0.how == .refused || $0.how == .waiting) }) else { return nil }
        if let spoken = one.spoken {
            change {
                $0.unsent.removeAll { $0.id == id }
                if let at = $0.uploads.firstIndex(where: { $0.id == spoken.id }) { $0.uploads[at].writes = true }
            }
            uploadAll()
            return nil
        }
        change {
            $0.unsent.removeAll { $0.id == id }
            for at in $0.uploads.indices where one.files?.contains($0.uploads[at].id) == true { $0.uploads[at].picked?.inBox = true }
        }
        return one.text
    }

    private func goOn() {
        for chat in Set(known.unsent.map(\.chat)) { sendAll(in: chat) }
        uploadAll()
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
                    // The server has to know of a recording before a message can have it. The rest of it can come later.
                    if let spoken = one.spoken, let upload = known.uploads.first(where: { $0.id == spoken.id }) { try await begin(upload) }
                    for file in one.files ?? [] { if let upload = known.uploads.first(where: { $0.id == file }) { try await begin(upload) } }
                    struct What: Encodable { var id: String; var text: String; var zone: String; var how: String?; var answer: String?; var files: [String]? }
                    let what = What(id: one.id, text: one.text, zone: TimeZone.current.identifier, how: one.interrupts != nil ? "interrupt" : one.queues == true ? "queue" : nil, answer: one.interrupts, files: one.spoken.map { [$0.id] } ?? one.files)
                    let sent = try await asker.ask(Wire.Sent.self, "POST", "/v1/chats/\(chat)/messages", what)
                    change {
                        if let message = sent.message { $0.state.apply(.message(message)) }
                        if let chat = sent.chat { $0.state.apply(.chat(chat)) }
                        $0.unsent.removeAll { $0.id == one.id }
                    }
                    uploadAll()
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

    // MARK: What was said

    /// The recordings that nobody has decided about.
    func leftSpoken() -> [Spoken] {
        let gone = Set(known.uploads.map(\.id))
        return saves.spoken().filter { !gone.contains($0.id) }
    }
    var recordings: Saves { saves }
    /// How much there is that only this phone has: messages, what was said, files in a message box, and what Fenir has
    /// the message of but not all the bytes.
    var waitsHere: Int {
        known.unsent.count + leftSpoken().count + known.uploads.filter { $0.writes || $0.picked?.inBox == true || $0.smallOf == nil && $0.has < $0.size && isSent($0) }.count
    }

    /// What was said is in the chat at once. Its words come from the server.
    @discardableResult func say(_ spoken: Spoken, to chat: String, interrupts: String? = nil, queues: Bool = false) -> String {
        let one = Unsent(id: Self.newID(), chat: chat, text: "", created: Self.now(), interrupts: interrupts, queues: queues ? true : nil, spoken: spoken), size = saves.size(of: spoken.id)
        change {
            $0.unsent.append(one)
            $0.uploads.append(Upload(id: spoken.id, chat: chat, size: size))
        }
        saves.took(spoken: spoken.id)
        sendAll(in: chat)
        uploadAll()
        return one.id
    }

    func writeOut(_ spoken: Spoken, for chat: String) {
        let size = saves.size(of: spoken.id)
        change { $0.uploads.append(Upload(id: spoken.id, chat: chat, size: size, writes: true)) }
        saves.took(spoken: spoken.id)
        uploadAll()
    }

    /// A message waits for the words of what was said, and the person doesn't want to.
    func goOnWithoutWords(_ file: String) async throws {
        struct What: Encodable {
            func encode(to encoder: any Encoder) throws {
                var all = encoder.container(keyedBy: Key.self)
                try all.encodeNil(forKey: .language) // left out, it would be heard again
            }
            enum Key: CodingKey { case language }
        }
        try await calling { _ = try await $0.ask(Anything.self, "PUT", "/v1/files/\(file)/heard", What()) }
    }

    /// The server hears of it, also if it knows it already, and says how much of it is there.
    private func begin(_ upload: Upload) async throws {
        if there.contains(upload.id) { return }
        struct What: Encodable { var id: String; var name: String; var size: Int; var voice: Bool?; var smallOf: String? }
        if let picture = upload.smallOf, let of = known.uploads.first(where: { $0.id == picture }) { try await begin(of) }
        let isSaid = upload.picked == nil && upload.smallOf == nil
        let file = try await asker.ask(Wire.OneFile.self, "POST", "/v1/files", What(id: upload.id, name: upload.name, size: upload.size, voice: isSaid ? true : nil, smallOf: upload.smallOf)).file
        there.insert(upload.id)
        took(file)
    }

    private func took(_ file: Wire.Kept) {
        change {
            guard let at = $0.uploads.firstIndex(where: { $0.id == file.id }) else { return }
            $0.uploads[at].has = file.has
            if file.state == "failed", $0.uploads[at].picked?.inBox == true { $0.uploads[at].picked?.problem = file.problem ?? String(localized: "Fenir can’t use this file.") }
        }
    }

    private func isSent(_ upload: Upload) -> Bool {
        if let picture = upload.smallOf { return known.uploads.first { $0.id == picture }.map(isSent) ?? true }
        return !upload.writes && upload.picked?.inBox != true && !known.unsent.contains { $0.spoken?.id == upload.id || $0.files?.contains(upload.id) == true }
    }
    private func copy(of picture: String) -> Upload? { known.uploads.first { $0.smallOf == picture } }

    private func drop(_ upload: Upload) {
        there.remove(upload.id)
        if let copy = copy(of: upload.id) { there.remove(copy.id) }
        change { $0.uploads.removeAll { $0.id == upload.id || $0.smallOf == upload.id } }
        if upload.picked != nil { saves.forget(given: upload.id, shown: false) } else if upload.smallOf == nil { saves.forget(spoken: upload.id, sound: true) }
    }

    /// One after the other, and the one with the least left first. It goes on after a lost connection or a closed app.
    private func uploadAll() {
        guard begun, !over else { return }
        // What is new doesn't wait for one that only waits for its time.
        if uploading {
            waits[resting]?.cancel()
            return
        }
        uploading = true
        Task {
            defer { uploading = false }
            var tries = 0
            // One that has to wait, for the words of it or because the server doesn't take it now, holds up no other.
            var later: [String: ContinuousClock.Instant] = [:], failed: [String: Int] = [:]
            func leave(_ upload: Upload, _ seconds: Int) {
                let before = failed[upload.id, default: 0]
                later[upload.id] = .now + max(.seconds(seconds), pace.send[min(before, pace.send.count - 1)])
                failed[upload.id] = before + 1
            }
            while !over {
                for upload in known.uploads where upload.has >= upload.size && isSent(upload) && copy(of: upload.id).map({ $0.has >= $0.size }) != false { drop(upload) }
                let all = known.uploads.filter { upload in
                    if upload.picked?.problem != nil { return false }
                    // A copy goes once its picture is there.
                    if let picture = upload.smallOf, let of = known.uploads.first(where: { $0.id == picture }), of.has < of.size || of.picked?.problem != nil { return false }
                    return upload.has < upload.size || upload.writes
                }
                if all.isEmpty { return }
                if !line.on {
                    await pause(.seconds(30))
                    continue
                }
                let now = ContinuousClock.now
                guard let next = all.filter({ later[$0.id].map { $0 <= now } != false }).min(by: { ($0.size - $0.has, $0.id) < ($1.size - $1.has, $1.id) }) else {
                    await pause((all.compactMap { later[$0.id] }.min() ?? now) - now, as: resting)
                    continue
                }
                do {
                    later[next.id] = try await step(next).map { .now + $0 }
                    if let has = known.uploads.first(where: { $0.id == next.id })?.has, has > next.has { failed[next.id] = nil }
                    tries = 0
                } catch let no as Refused where no.status == 401 {
                    return signedOut()
                } catch let no as Refused where no.status != 429 && no.status < 500 {
                    if let has = no.has {
                        change { if let at = $0.uploads.firstIndex(where: { $0.id == next.id }) { $0.uploads[at].has = min(has, next.size) } }
                        continue
                    }
                    there.remove(next.id)
                    // One whose message is there was deleted, or can't be used, and the chat says so. Another begins anew.
                    if isSent(next) { drop(next) } else if next.picked != nil || next.smallOf != nil, no.status != 404 {
                        change { if let at = $0.uploads.firstIndex(where: { $0.id == next.smallOf ?? next.id }) { $0.uploads[at].picked?.problem = no.why } }
                    } else if next.writes, no.status != 404 { notWritten(next, no.why) } else { leave(next, 0) }
                } catch let no as Refused where no.status >= 500 {
                    leave(next, no.wait)
                } catch {
                    if over { return }
                    await pause(max(.seconds((error as? Refused)?.wait ?? 0), pace.send[min(tries, pace.send.count - 1)]))
                    tries += 1
                }
            }
        }
    }

    /// Gives how long to leave it alone, if there is nothing to do but wait.
    private func step(_ upload: Upload) async throws -> Duration? {
        if !there.contains(upload.id) {
            if !isSent(upload) {
                try await begin(upload)
                return nil
            }
            // To begin one again whose message has arrived would bring back what was deleted.
            took(try await asker.ask(Wire.OneFile.self, "GET", "/v1/files/\(upload.id)").file)
            there.insert(upload.id)
            return nil
        }
        if upload.has < upload.size {
            guard let some = await saves.bytes(of: upload, from: upload.has, most: piece), !some.isEmpty else {
                // This phone can't read it any more.
                if upload.picked?.inBox == true {
                    change { if let at = $0.uploads.firstIndex(where: { $0.id == upload.id }) { $0.uploads[at].picked?.problem = String(localized: "This phone can’t read it any more. Add it again.") } }
                    return nil
                }
                if upload.writes { change { $0.uploads.removeAll { $0.id == upload.id } } } else { drop(upload) }
                return nil
            }
            let start = ContinuousClock.now
            took(try await asker.ask(Wire.OneFile.self, "PUT", "/v1/files/\(upload.id)/bytes?at=\(upload.has)", data: some, type: "application/octet-stream", within: 120).file)
            let time = ContinuousClock.now - start
            if time < .milliseconds(700) { piece = min(1 << 20, piece * 2) } else if time > .seconds(4) { piece = max(32 * 1024, piece / 2) }
            return nil
        }
        let file = try await asker.ask(Wire.OneFile.self, "GET", "/v1/files/\(upload.id)").file
        if file.state == "ready", file.heard == nil {
            notWritten(upload, String(localized: "Nothing is written out on this Fenir."))
        } else if let words = file.words {
            drop(upload)
            changed(.wrote(words: words, chat: upload.chat))
            _ = try? await asker.ask(Anything.self, "DELETE", "/v1/files/\(upload.id)")
        } else if file.state == "failed" || file.heard?.state == "failed" {
            notWritten(upload, file.problem ?? file.heard?.problem ?? String(localized: "What you said couldn’t be written out."))
        } else if file.heard?.state == "none" {
            notWritten(upload, String(localized: "Nobody was heard in it."))
        } else { return pace.words }
        return nil
    }

    /// Nothing of what was said is lost by that. It waits for the person again.
    private func notWritten(_ upload: Upload, _ why: String) {
        let spoken = Spoken(id: Self.newID(), chat: upload.chat, started: Self.now(), seconds: nil)
        guard saves.again(upload.id, as: spoken) else { return drop(upload) }
        there.remove(upload.id)
        change { $0.uploads.removeAll { $0.id == upload.id } }
        changed(.notWritten(why, spoken))
        Task { [asker] in _ = try? await asker.ask(Anything.self, "DELETE", "/v1/files/\(upload.id)") }
    }

    // MARK: Files

    /// Into the message box. They begin to go at once, and are sent with the next message. Gives the names of those that couldn't be taken in.
    func attach(_ picked: [Picked], to chat: String) async -> [String] {
        var failed: [String] = []
        for one in picked {
            let id = Self.newID()
            guard let taken = await saves.take(one.file, as: id), taken.size > 0, !over else {
                try? FileManager.default.removeItem(at: one.file)
                saves.forget(given: id, shown: true)
                if !over { failed.append(one.name) }
                continue
            }
            change {
                $0.uploads.append(Upload(id: id, chat: chat, name: one.name, size: taken.size, picked: .init(wide: taken.copy?.wide, high: taken.copy?.high)))
                if let copy = taken.copy { $0.uploads.append(Upload(id: Self.newID(), chat: chat, name: one.name, size: copy.size, smallOf: id)) }
            }
            uploadAll()
        }
        return failed
    }

    /// Out of the message box again. The server lets go of it too, now or after a day.
    func detach(_ id: String) {
        guard let upload = known.uploads.first(where: { $0.id == id && $0.picked?.inBox == true }) else { return }
        let told = there.contains(id) || upload.has > 0
        drop(upload)
        saves.forget(given: id, shown: true)
        if told { Task { [asker] in _ = try? await asker.ask(Anything.self, "DELETE", "/v1/files/\(id)") } }
    }

    /// A picture as it is shown: small, and without where it was taken. One ID is always the same picture.
    func shown(_ id: String) async -> Data? {
        if let saved = await saves.shown(id) { return saved }
        guard let id = Self.part(id), let heard = try? await asker.way.ask("GET", "/v1/files/\(id)/picture", headers: asker.headers, body: nil, within: 60), heard.status == 200, !over else { return nil }
        saves.write(shown: id, heard.body)
        return heard.body
    }

    /// All of a file, to look at it or give it on. It goes when the app is opened the next time.
    func whole(_ file: Attached) async throws -> URL {
        guard let id = Self.part(file.id) else { throw NoAnswer() }
        return try await load("/v1/files/\(id)/content", to: saves.placeToOpen(id, name: file.name))
    }
    /// All that a command printed, the same way. Each time in a place of its own, since it can be asked for again before it came.
    func output(of command: String, in chat: String) async throws -> URL {
        guard let id = Self.part(command) else { throw NoAnswer() }
        return try await load("/v1/chats/\(chat)/commands/\(id)/output", to: saves.placeToOpen(UUID().uuidString, name: "output.txt"))
    }
    private func load(_ path: String, to: URL) async throws -> URL {
        do {
            let status = try await asker.way.load(path, headers: asker.headers, to: to)
            if over { throw CancellationError() }
            guard status == 200 else {
                throw Refused(status: status, why: status == 404 ? String(localized: "This file isn’t there any more.") : String(localized: "Fenir couldn’t send this file."))
            }
            return to
        } catch {
            try? FileManager.default.removeItem(at: to)
            // Whoever signed in since hears nothing of it.
            throw over ? CancellationError() : error
        }
    }
    private static func part(_ id: String) -> String? { id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && !id.isEmpty ? id : nil }

    // MARK: Tasks and sessions

    /// A page of a bot's tasks, also of those that are over. `words`: that are in them.
    func tasks(of bot: String, words: String, before: String?) async throws -> (chats: [String], next: String?) {
        var query = [URLQueryItem(name: "bot", value: bot)]
        if !words.isEmpty { query.append(URLQueryItem(name: "words", value: words)) }
        if let before { query.append(URLQueryItem(name: "before", value: before)) }
        var all = URLComponents()
        all.queryItems = query
        // A plus is a blank in a query, unless it is written out.
        let asked = (all.percentEncodedQuery ?? "").replacing("+", with: "%2B")
        var page = Wire.Tasks(tasks: [])
        try await calling { page = try await $0.ask(Wire.Tasks.self, "GET", "/v1/tasks?\(asked)") }
        change { for chat in page.tasks { $0.state.apply(.chat(chat)) } }
        return (page.tasks.map(\.id), page.next)
    }

    /// Asks for something that isn't kept on this phone.
    func ask<T: Decodable & Sendable>(_ what: T.Type, _ method: String, _ path: String, _ body: (any Encodable & Sendable)? = nil, within seconds: TimeInterval = 60) async throws -> T {
        var answer: T?
        try await calling { answer = if let body { try await $0.ask(what, method, path, body, within: seconds) } else { try await $0.ask(what, method, path, within: seconds) } }
        guard let answer, !over else { throw CancellationError() }
        return answer
    }
    /// A list that only shows, as it was last. The server has it.
    func kept<T: Decodable>(_ list: String) -> T? { over ? nil : saves.read(list: list) }
    func keep(_ value: some Encodable & Sendable, as list: String) { if !over { saves.write(value, list: list) } }
    /// Chats that came with something else.
    func take(_ chats: [Wire.Chat]) { change { for chat in chats { $0.state.apply(.chat(chat)) } } }
    func isGone(known chat: String) -> Bool { known.state.gone.contains(chat) }

    /// Changes one of the person's bots.
    func change(bot: String, _ body: any Encodable & Sendable) async throws {
        let answer = try await ask(Wire.OneBot.self, "PATCH", "/v1/bots/\(bot)", body)
        change { $0.state.apply(.bot(answer.bot)) }
    }
    /// All of the person's bots, as they want them.
    func order(bots: [String]) async throws {
        let answer = try await ask(Wire.Bots.self, "PUT", "/v1/bots/order", ["bots": bots])
        change { for bot in answer.bots { $0.state.apply(.bot(bot)) } }
    }
    /// The chat answers with its bot's model again.
    func useBotsModel(in chat: String) async throws {
        try await changing { try await $0.ask(Wire.OneChat.self, "PATCH", "/v1/chats/\(chat)", ["model": String?.none]) }
    }

    /// More sessions of all bots, older than those that are known. Says whether there are still more.
    func moreSessions() async throws -> Bool {
        guard let before = known.next else { return false }
        var page = Wire.Chats(chats: [])
        try await calling { page = try await $0.ask(Wire.Chats.self, "GET", "/v1/chats?before=\(before)") }
        change {
            for chat in page.chats { $0.state.apply(.chat(chat)) }
            if $0.next == before { $0.next = page.next }
        }
        return known.next != nil
    }

    func beginSession(with bot: String) async throws -> String {
        let id = Self.newID()
        try await changing { try await $0.ask(Wire.OneChat.self, "POST", "/v1/chats", ["id": id, "bot": bot]) }
        return id
    }
    /// One that isn't known here yet, or not as it is now.
    func find(_ chat: String) async throws {
        try await changing { try await $0.ask(Wire.OneChat.self, "GET", "/v1/chats/\(chat)") }
    }
    func rename(_ chat: String, _ title: String) async throws {
        try await changing { try await $0.ask(Wire.OneChat.self, "PATCH", "/v1/chats/\(chat)", ["title": title]) }
    }
    func stopTask(_ chat: String) async throws { try await calling { _ = try await $0.ask(Anything.self, "POST", "/v1/tasks/\(chat)/stop") } }
    /// It waits for other tasks, or for an answer that the person doesn't have.
    func goWithout(_ chat: String) async throws {
        let way = known.state.chats[chat]?.task?.canBegin == true ? "begin" : "without"
        try await changing { try await $0.ask(Wire.OneChat.self, "POST", "/v1/tasks/\(chat)/\(way)") }
    }
    /// How many tokens a task may use in all. Nil: as many as it needs.
    func allow(_ chat: String, _ most: Int?) async throws {
        struct What: Encodable {
            var most: Int?
            func encode(to encoder: any Encoder) throws {
                var all = encoder.container(keyedBy: Key.self)
                try all.encode(most, forKey: .most) // also when it is null, which takes the limit away
            }
            enum Key: CodingKey { case most }
        }
        try await changing { try await $0.ask(Wire.OneChat.self, "PATCH", "/v1/tasks/\(chat)", What(most: most)) }
    }
    func delete(_ chat: String) async throws {
        try await calling { _ = try await $0.ask(Anything.self, "DELETE", "/v1/chats/\(chat)") }
        isGone(chat)
    }
    private func changing(_ f: @escaping (Asker) async throws -> Wire.OneChat) async throws {
        try await calling {
            let answer = try await f($0)
            self.change { $0.state.apply(.chat(answer.chat)) }
        }
    }

    // MARK: What the person decides

    /// Has one that waits go another way, or now.
    func change(waiting message: String, in chat: String, to way: Sending, answer: String? = nil) async throws {
        struct What: Encodable { var how: String; var answer: String? }
        let now = try await ask(Wire.OneChat.self, "PATCH", "/v1/chats/\(chat)/waiting/\(message)", What(how: way.rawValue, answer: answer))
        change { $0.state.apply(.chat(now.chat)) }
    }
    /// Takes one out that waits. Asked until there is an answer: Fenir may have it out already, and then its words are only here.
    func drop(waiting message: String, in chat: String, withFiles: Bool) async throws {
        var tries = 0
        while true {
            do {
                let now = try await ask(Wire.OneChat.self, "DELETE", "/v1/chats/\(chat)/waiting/\(message)" + (withFiles ? "?files=drop" : ""))
                return change {
                    $0.state.apply(.chat(now.chat))
                    $0.unsent.removeAll { $0.id == message } // word that it had arrived may never have come
                }
            } catch {
                var wait = pace.send[min(tries, pace.send.count - 1)]
                if let no = error as? Refused {
                    guard no.status == 429 || no.status >= 500 else { throw no }
                    wait = max(.seconds(no.wait), wait)
                }
                if !over { await pause(wait) }
                if over { throw error }
                tries += 1
            }
        }
    }

    /// Ends an answer. What was written of it stays.
    func stop(_ message: String, in chat: String) async throws {
        try await asked { try await $0.ask(Wire.OneMessage.self, "POST", "/v1/chats/\(chat)/stop", ["message": message]) }
    }

    /// A command and all that it started. `wait`: false once the person doesn't wait any more for a computer that is away to say that it did.
    func stop(command: String, in chat: String, wait: Bool) async throws {
        guard let id = Self.part(command) else { throw NoAnswer() }
        try await calling { _ = try await $0.ask(Anything.self, "POST", "/v1/chats/\(chat)/commands/\(id)/stop", wait ? [:] : ["wait": false]) }
    }
    func hasRun(_ chat: String) async throws -> Bool {
        struct It: Decodable { var ran: Bool? }
        return try await ask(It.self, "GET", "/v1/chats/\(chat)").ran == true
    }
    func clearFiles(of chat: String) async throws {
        try await calling { _ = try await $0.ask(Anything.self, "DELETE", "/v1/chats/\(chat)/commands/files") }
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
