import Foundation
import UIKit

/// Keeps what the screens show at what is known of one person's Fenir.
@MainActor final class Feed: Besides {
    let household: Household
    let live: Live
    private var talks: [String: Talk] = [:]
    /// Each bot's own picture, by the picture's ID, and those that are on their way.
    private var pictures: [String: UIImage] = [:]
    private var fetching: Set<String> = []
    /// The same for those that move.
    private var moving: [String: Data] = [:]
    private var fetchingMoving: Set<String> = []
    /// Those that the bots had when that was last looked at.
    private var had: Set<String>?
    private let voice: Voice
    private let schedules: Schedules
    /// The app is in front of the person. What comes in behind it stays unread.
    var isInFront = true { didSet { if isInFront { readOpen() } } }

    /// `learned`: how Fenir said last that it is reached.
    init(live: Live, address: URL, learned: @escaping () -> Learned? = { nil }) {
        self.live = live
        let role = live.me.role == "owner" ? String(localized: "Household owner") : live.me.role == "guest" ? String(localized: "Guest of the household") : String(localized: "Member of the household")
        household = Household(person: Person(name: live.me.name, role: role))
        household.address = address.forBrowsers?.host() ?? address.link?.name ?? String(localized: "At home")
        let person = live.me.person
        household.usualWay = Sending.usual(of: person)
        household.keepUsualWay = { $0.keep(for: person) }
        voice = Voice(live: live)
        schedules = Schedules(live: live)
        household.unsent = { [weak live] in live?.waitsHere ?? 0 }
        household.besidesSource = self
        household.caring = self
        household.account = AccountSource(live: live, home: address, learned: learned)
        household.providers = Providers(live: live)
        household.schedules = schedules
        live.changed = { [weak self] in self?.changed($0) }
        lists()
    }

    private func changed(_ change: Live.Change) {
        switch change {
        case .lists: lists()
        case .messages(let chat): refresh(chat)
        case .box(let chat): talks[chat]?.showBox()
        case .other("models"):
            household.changes["models", default: 0] += 1
            if household.models != nil { Task { try? await loadModels() } }
        case .other("memory"): household.memoryChanges += 1
        case .other("schedules"): schedules.refresh()
        case .other(let what): household.changes[what, default: 0] += 1
        case .wrote(let words, let chat): household.wrote(words, chat)
        case .notWritten(let why, _):
            household.tell(String(localized: "\(why) What you said is still here, and you can send it as it is."))
            household.conversationsChanged() // which offers it again
        case .tooLate: household.tell(String(localized: "Your message is in the chat already."))
        case .line:
            household.isOffline = live.line.told
            for chat in talks.keys { refresh(chat) }
            // A picture that didn't come without it is asked for again.
            if live.line.on {
                lists()
                schedules.refresh()
                // Home says so if there is none to answer.
                if household.models == nil { Task { try? await loadModels() } }
            }
        }
    }

    /// A card in a chat can name one.
    func modelsCame() { for chat in talks.keys { refresh(chat) } }

    /// As the person wants their bots, while Fenir doesn't have it yet.
    private var order: [String]?
    private var ordering: Task<Void, any Error>?
    private var orders = 0

    /// It shows at once. One after the other goes out, and one that was passed over never does.
    func order(_ chats: [String]) async throws {
        let bots = live.known.state.bots.values, before = ordering
        let wanted = chats.compactMap { chat in bots.first { $0.chat == chat }?.id }
        order = wanted
        orders += 1
        lists()
        let mine = orders, task = Task { [weak self] in
            _ = await before?.result
            guard let self, mine == self.orders, !self.live.over else { return }
            defer {
                if mine == self.orders {
                    self.order = nil
                    self.lists()
                }
            }
            // How one went that the person has changed since says nothing any more.
            do { try await self.live.order(bots: wanted) } catch { if mine == self.orders { throw error } }
        }
        ordering = task
        try await task.value
    }

    private func lists() {
        dropPictures()
        let bots = Wire.Bot.inOrder(live.known.state.bots.values, wanted: order)
        let before = Dictionary(uniqueKeysWithValues: household.conversations.map { ($0.id, $0) })
        var all: [Conversation] = [], facts: [Bot.ID: BotFacts] = [:]
        for bot in bots {
            let shown = self.bot(bot), conversation = before[bot.chat] ?? Conversation(id: bot.chat, bot: shown)
            if talks[bot.chat] == nil {
                let talk = Talk(conversation, live: live, schedules: schedules, models: { [weak self] in self?.household.models }) { [weak self] in self?.looked(bot.chat) }
                talks[bot.chat] = talk
                conversation.talk = talk
            }
            talks[bot.chat]?.show(bot: shown, mine: talks[bot.chat]?.sent())
            all.append(conversation)
            if let model = bot.model { facts[bot.chat] = BotFacts(model: model.model) }
        }
        let owns = Dictionary(uniqueKeysWithValues: bots.map { ($0.chat, OwnBot($0, chat: live.known.state.chats[$0.chat])) })
        if household.owns != owns { household.owns = owns }
        let beside = showBesides(bots)
        for gone in talks.keys.filter({ chat in !(all + beside).contains { $0.id == chat } }) { talks[gone] = nil }
        if household.facts != facts { household.facts = facts }
        if household.conversations.map(\.id) != all.map(\.id) { household.conversations = all }
        household.isLoading = all.isEmpty && !live.known.listed
        let writesOut = Set(live.known.uploads.filter(\.writes).map(\.chat))
        if household.writesOut != writesOut { household.writesOut = writesOut }
        if live.known.hears == true { if household.microphone == nil { household.microphone = voice } } else if household.microphone != nil { household.microphone = nil }
        household.unsentIsOnlyHere = !live.unsentKept && !live.known.unsent.isEmpty
        // Home shows what each bot said last, and what it asks.
        let chats = Set(bots.map(\.chat) + beside.map(\.id))
        if live.onScreen != chats { live.onScreen = chats }
        schedules.look()
        readOpen()
    }

    /// Nobody is heard any more, as when they sign out. `keeps`: what was said stays for when they are back.
    func end(keeps: Bool) { voice.end(keeps: keeps) }

    private func refresh(_ chat: String) {
        guard let conversation = (household.conversations + household.conversationsBeside).first(where: { $0.id == chat }), let talk = talks[chat] else { return }
        talk.show(bot: conversation.bot, mine: talk.sent())
        readOpen()
    }

    private func looked(_ chat: String) {
        readOpen()
        refresh(chat)
    }

    private func readOpen() {
        guard isInFront, let open = (household.conversations + household.conversationsBeside).first(where: \.isOpen) else { return }
        talks[open.id]?.read()
    }

    // MARK: Tasks and sessions

    /// The one that was opened last. What needs the person is beside it, since Home asks it.
    private var opened: String?
    /// Where something was said before the app broke off. It is offered there.
    private lazy var spokenIn = Set(live.leftSpoken().map(\.chat))

    private func showBesides(_ bots: [Wire.Bot]) -> [Conversation] {
        let of = Dictionary(uniqueKeysWithValues: bots.map { ($0.id, $0) }), chats = live.known.state.chats.values.filter { $0.kind != .botChat && of[$0.bot] != nil }.sorted { ($0.active, $0.id) > ($1.active, $1.id) }
        let all = chats.map { Beside($0, of: of[$0.bot]!.chat) }
        if household.besides != all { household.besides = all }
        // A task's helpers are its own business.
        let tasks = Set(all.filter(\.isTask).map(\.id))
        let goingOn = zip(chats, all).filter { chat, it in it.isTask && it.goesOn && !tasks.contains(chat.task?.from ?? "") }.map { _, it in GoingOn(id: it.id, bot: it.bot, name: it.title, state: it.inShort, activity: it.activity) }
        if household.goingOn != goingOn { household.goingOn = goingOn }
        let before = Dictionary(uniqueKeysWithValues: household.conversationsBeside.map { ($0.id, $0) })
        let shown = zip(chats, all).filter { chat, it in chat.id == opened || chat.doing == .asks || spokenIn.contains(chat.id) || before[chat.id]?.isOpen == true }.map { chat, it in
            let bot = self.bot(of[chat.bot]!), conversation = before[chat.id] ?? Conversation(id: chat.id, bot: bot)
            if talks[chat.id] == nil {
                let talk = Talk(conversation, live: live, schedules: schedules, models: { [weak self] in self?.household.models }) { [weak self] in self?.looked(chat.id) }
                talks[chat.id] = talk
                conversation.talk = talk
            }
            conversation.show(beside: it)
            talks[chat.id]?.show(bot: bot, mine: talks[chat.id]?.sent())
            return conversation
        }
        if household.conversationsBeside.map(\.id) != shown.map(\.id) { household.conversationsBeside = shown }
        return shown
    }

    func conversation(_ chat: String) -> Conversation? {
        opened = chat
        lists()
        return household.conversationsBeside.first { $0.id == chat }
    }

    func find(_ chat: String) async throws { try await live.find(chat) }

    /// Where a list of tasks goes on, by the bot and the words that it was asked for.
    private var pages: [[String]: String] = [:]

    func tasks(of bot: String, words: String, more: Bool) async throws -> (found: [String], more: Bool) {
        guard let it = live.known.state.bots.values.first(where: { $0.chat == bot }) else { return ([], false) }
        let page = try await live.tasks(of: it.id, words: words, before: more ? pages[[bot, words]] : nil)
        pages[[bot, words]] = page.next
        return (page.chats, page.next != nil)
    }
    func sessions(more: Bool) async throws -> Bool { more ? try await live.moreSessions() : live.known.next != nil }
    func begin(with bot: String) async throws -> String {
        guard let it = live.known.state.bots.values.first(where: { $0.chat == bot }) else { throw NoAnswer() }
        return try await live.beginSession(with: it.id)
    }
    func act(_ act: BesideAct, on chat: String) async throws {
        switch act {
        case .stop: try await live.stopTask(chat)
        case .goWithout: try await live.goWithout(chat)
        case .allowMore:
            let task = live.known.state.chats[chat]?.task
            try await live.allow(chat, max(task?.most ?? 0, task?.used ?? 0) + Self.more)
        case .noLimit: try await live.allow(chat, nil)
        case .rename(let title): try await live.rename(chat, title)
        case .delete: try await live.delete(chat)
        }
    }
    /// How many more tokens "Allow more" gives a task, as in the web app.
    nonisolated static let more = 2_000_000

    // MARK: Bots

    private func bot(_ bot: Wire.Bot) -> Bot {
        let color = BotColor.of(bot), face: Bot.Face
        if let id = bot.picture?.id, let picture = pictures[id] {
            face = .picture(picture)
            // How it stands still is enough until the rest is here.
            if bot.picture?.moves == true, moving[id] == nil { fetchMoving(id, of: bot.id) }
        } else {
            if let id = bot.picture?.id { fetch(id, of: bot.id) }
            if let shape = bot.face?.shape, let drawing = Drawing.named(shape) { face = .drawn(drawing) } else { face = .letter(String(bot.name.prefix(1)), color) }
        }
        return Bot(id: bot.id, name: bot.name, role: Self.job(bot.instructions), face: face, color: color, moving: bot.picture.flatMap { own in moving[own.id].map { Bot.Moving(id: own.id, data: $0) } })
    }

    /// The first sentence of what it is for.
    nonisolated static func job(_ instructions: String?) -> String {
        let text = (instructions ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let line = text.prefix { !$0.isNewline }, sentence = line.firstRange(of: ". ").map { line[..<$0.lowerBound] } ?? line
        let whole = sentence.hasSuffix(".") ? sentence.dropLast() : sentence
        return whole.count > 60 ? whole.prefix(59).trimmingCharacters(in: .whitespaces) + "…" : String(whole)
    }

    private func fetch(_ id: String, of bot: String) {
        guard fetching.insert(id).inserted else { return }
        Task { [weak self] in
            // Larger than any place it is shown in.
            let picture = await self?.untilItComes(id, of: bot, moving: false) { await UIImage.small($0, longest: 320) }
            self?.fetching.remove(id)
            guard let self, let picture else { return }
            self.pictures[id] = picture
            self.lists()
        }
    }
    private func fetchMoving(_ id: String, of bot: String) {
        guard fetchingMoving.insert(id).inserted else { return }
        Task { [weak self] in
            let data = await self?.untilItComes(id, of: bot, moving: true) { $0 }
            self?.fetchingMoving.remove(id)
            guard let self, let data else { return }
            self.moving[id] = data
            self.lists()
        }
    }
    /// Asks again, later each time, as long as the bot has this picture. Nil once it has another one.
    private func untilItComes<T: Sendable>(_ id: String, of bot: String, moving: Bool, as made: @Sendable (Data) async -> T?) async -> T? {
        var pause = Duration.seconds(1)
        while !live.over, live.known.state.bots[bot]?.picture?.id == id {
            if let data = await live.picture(id, of: bot, moving: moving), let all = await made(data) { return live.known.state.bots[bot]?.picture?.id == id ? all : nil }
            try? await Task.sleep(for: pause)
            pause = min(pause * 2, .seconds(300))
        }
        return nil
    }
    /// Those that no bot has any more.
    private func dropPictures() {
        let has = Set(live.known.state.bots.values.compactMap(\.picture?.id))
        guard live.known.listed, has != had else { return }
        had = has
        live.dropPictures() // also when it was another device that changed one
        if !pictures.keys.allSatisfy(has.contains) { pictures = pictures.filter { has.contains($0.key) } }
        if !moving.keys.allSatisfy(has.contains) { moving = moving.filter { has.contains($0.key) } }
    }
}

extension BotColor {
    /// What the person picked, or what its own picture, its drawing or its letter brings. As `colorOf` in Fenir's web app.
    static func of(_ bot: Wire.Bot) -> BotColor {
        let named: [String: UInt32] = ["iris": 0xA490FF, "ice": 0x62CEFF, "blue": 0x8FB0FF, "mint": 0x7FDCC4, "lime": 0xC5DF7C, "amber": 0xF0B98A, "rose": 0xF79AB8, "orchid": 0xD99CF5]
        if let color = bot.face?.color.flatMap({ named[$0] }) { return BotColor(hex: color) }
        if let own = bot.picture?.color.flatMap({ BotColor(hex: $0) }) { return own }
        if let shape = bot.face?.shape, let drawing = Drawing.named(shape) { return drawing.color }
        let letters: [UInt32] = [0xA490FF, 0x62CEFF, 0x7FDCC4, 0xD99CF5, 0xF0B98A, 0x9FB4FF]
        let n = bot.id.utf16.reduce(UInt32(7)) { $0 &* 31 &+ UInt32($1) }
        return BotColor(hex: letters[Int(n) % letters.count])
    }

    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}
