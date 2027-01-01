import Foundation
import UIKit

/// Keeps what the screens show at what is known of one person's Fenir.
@MainActor final class Feed {
    let household: Household
    let live: Live
    private var talks: [String: Talk] = [:]
    /// Each bot's own picture, by the picture's ID, and those that are on their way.
    private var pictures: [String: UIImage] = [:]
    private var fetching: Set<String> = []
    /// The app is in front of the person. What comes in behind it stays unread.
    var isInFront = true { didSet { if isInFront { readOpen() } } }

    init(live: Live, address: URL) {
        self.live = live
        let role = live.me.role == "owner" ? String(localized: "Household owner") : live.me.role == "guest" ? String(localized: "Guest of the household") : String(localized: "Member of the household")
        household = Household(person: Person(name: live.me.name, role: role))
        household.address = address.host() ?? address.absoluteString
        household.unsent = { [weak live] in live?.known.unsent.count ?? 0 }
        live.changed = { [weak self] in self?.changed($0) }
        lists()
    }

    private func changed(_ change: Live.Change) {
        switch change {
        case .lists: lists()
        case .messages(let chat): refresh(chat)
        case .line:
            household.isOffline = live.line.told
            for chat in talks.keys { refresh(chat) }
            // A picture that didn't come without it is asked for again.
            if live.line.on { lists() }
        }
    }

    private func lists() {
        let bots = live.known.state.bots.values.sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
        let before = Dictionary(uniqueKeysWithValues: household.conversations.map { ($0.id, $0) })
        var all: [Conversation] = [], facts: [Bot.ID: BotFacts] = [:]
        for bot in bots {
            let shown = self.bot(bot), conversation = before[bot.chat] ?? Conversation(id: bot.chat, bot: shown)
            if talks[bot.chat] == nil {
                let talk = Talk(conversation, live: live) { [weak self] in self?.looked(bot.chat) }
                talks[bot.chat] = talk
                conversation.talk = talk
            }
            talks[bot.chat]?.show(bot: shown, mine: talks[bot.chat]?.sent())
            all.append(conversation)
            if let model = bot.model { facts[bot.chat] = BotFacts(model: model.model) }
        }
        for gone in talks.keys.filter({ chat in !all.contains { $0.id == chat } }) { talks[gone] = nil }
        if household.facts != facts { household.facts = facts }
        if household.conversations.map(\.id) != all.map(\.id) { household.conversations = all }
        household.isLoading = all.isEmpty && !live.known.listed
        household.unsentIsOnlyHere = !live.unsentKept && !live.known.unsent.isEmpty
        // Home shows what each bot said last, and what it asks.
        let chats = Set(bots.map(\.chat))
        if live.onScreen != chats { live.onScreen = chats }
        readOpen()
    }

    private func refresh(_ chat: String) {
        guard let conversation = household.conversations.first(where: { $0.id == chat }), let talk = talks[chat] else { return }
        talk.show(bot: conversation.bot, mine: talk.sent())
        readOpen()
    }

    private func looked(_ chat: String) {
        readOpen()
        refresh(chat)
    }

    private func readOpen() {
        guard isInFront, let open = household.conversations.first(where: \.isOpen) else { return }
        talks[open.id]?.read()
    }

    // MARK: Bots

    private func bot(_ bot: Wire.Bot) -> Bot {
        let color = BotColor.of(bot), face: Bot.Face
        if let id = bot.picture?.id, let picture = pictures[id] {
            face = .picture(picture)
        } else {
            if let id = bot.picture?.id { fetch(id, of: bot.id) }
            if let shape = bot.face?.shape, let drawing = Drawing.named(shape) { face = .drawn(drawing) } else { face = .letter(String(bot.name.prefix(1)), color) }
        }
        return Bot(id: bot.id, name: bot.name, role: Self.job(bot.instructions), face: face, color: color)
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
        Task { [weak self, live] in
            let data = await live.picture(id, of: bot)
            // Larger than any place it is shown in, and decoded before it is drawn.
            let picture = await data.flatMap { UIImage(data: $0) }?.byPreparingThumbnail(ofSize: CGSize(width: 320, height: 320))
            guard let self else { return }
            guard let picture else {
                // It is tried again when something of the bots changes.
                self.fetching.remove(id)
                return
            }
            self.pictures[id] = picture
            self.lists()
        }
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
