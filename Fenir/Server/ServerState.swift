import Foundation

/// A person's bots and chats as far as this phone knows them, and how an update changes that. The same as `apply` and
/// `loaded` in Fenir's `packages/protocol/src/app.ts`, and tested with the same recordings.
struct ServerState: Equatable, Sendable {
    private(set) var bots: [String: Wire.Bot] = [:]
    private(set) var chats: [String: Wire.Chat] = [:]
    /// The oldest first.
    private(set) var messages: [String: [Wire.Message]] = [:]
    /// Chats whose messages have to be loaded again when they are shown.
    private(set) var reload: Set<String> = []
    /// Those of them that can have a hole before what is new.
    private(set) var old: Set<String> = []
    /// Deleted ones, so that an older copy doesn't bring them back.
    private(set) var gone: Set<String> = []
    private(set) var goneBots: Set<String> = []

    mutating func apply(_ update: Wire.Update) {
        switch update {
        case .start, .changed: break
        case .startOver: self = ServerState()
        case .farBehind(let gone, let bots):
            for chat in gone { drop(chat) }
            for bot in bots { dropBot(bot) }
            loadAllAgain()
        case .bot(let bot):
            if goneBots.contains(bot.id) || (bots[bot.id]?.n ?? -1) >= bot.n { return }
            bots[bot.id] = bot
        case .botGone(let bot): dropBot(bot)
        case .gone(let chat): drop(chat)
        case .chat(let chat):
            if gone.contains(chat.id) || goneBots.contains(chat.bot) || (chats[chat.id]?.n ?? -1) >= chat.n { return }
            chats[chat.id] = chat
        case .message(let message): put(message)
        case .text(let chat, let message, let at, let text): write(text, at: at, in: message, of: chat)
        }
    }

    /// Puts in a page of a chat's messages that was loaded. After the latest one, it needs no loading again.
    mutating func loaded(_ page: [Wire.Message], of chat: String, latest: Bool) {
        if latest, let first = page.first, old.contains(chat) { messages[chat]?.removeAll { $0.created < first.created } }
        for message in page { put(message) }
        guard latest else { return }
        reload.remove(chat)
        old.remove(chat)
        // An empty one is known too, or nothing would say when it has to be loaded again.
        if !gone.contains(chat), messages[chat] == nil { messages[chat] = [] }
    }

    mutating func loadAgain(_ chat: String, hole: Bool) {
        reload.insert(chat)
        if hole { old.insert(chat) }
    }

    /// What is here may still be shown until all of it has come again.
    mutating func loadAllAgain() {
        reload.formUnion(messages.keys)
        old.formUnion(messages.keys)
    }

    /// Chats that the list would have had, if they were still there. They come back by themselves if they are.
    mutating func keepChats(where stays: (Wire.Chat) -> Bool) { chats = chats.filter { stays($0.value) } }

    /// Bots that were deleted while nobody was told.
    mutating func drop(bots ids: Set<String>) { bots = bots.filter { !ids.contains($0.key) } }

    /// Read here, so an older copy that is still on its way doesn't make it unread again.
    mutating func read(_ chat: String, upTo created: Int) {
        if let was = chats[chat], (was.read ?? 0) < created { chats[chat]?.read = created }
    }

    /// As the oldest that there can be, it gives way to whatever comes. For what another version of the app saved.
    mutating func makeOldest() {
        bots = bots.mapValues { var it = $0; it.n = 0; return it }
        chats = chats.mapValues { var it = $0; it.n = 0; return it }
        messages = messages.mapValues { $0.map { var it = $0; it.n = 0; return it } }
        loadAllAgain()
    }

    /// Saved messages that were read later than the rest. `oldest`: see `makeOldest`.
    mutating func add(_ saved: [String: [Wire.Message]], oldest: Bool) {
        for (chat, all) in saved where messages[chat] == nil && !gone.contains(chat) {
            messages[chat] = oldest ? all.map { var it = $0; it.n = 0; return it } : all
            if oldest { loadAgain(chat, hole: true) }
        }
    }

    private mutating func drop(_ chat: String) {
        chats[chat] = nil
        messages[chat] = nil
        reload.remove(chat)
        old.remove(chat)
        gone.insert(chat)
    }

    private mutating func dropBot(_ bot: String) {
        for chat in chats.values where chat.bot == bot { drop(chat.id) }
        bots[bot] = nil
        goneBots.insert(bot)
    }

    private mutating func put(_ message: Wire.Message) {
        if gone.contains(message.chat) { return }
        var all = messages.removeValue(forKey: message.chat) ?? []
        defer { messages[message.chat] = all }
        if let at = all.lastIndex(where: { $0.id == message.id }) {
            let have = all[at]
            if have.n > message.n || (have.n == message.n && have.text.utf16.count >= message.text.utf16.count) { return }
            all.remove(at: at)
        }
        all.insert(message, at: (all.lastIndex { $0.created < message.created } ?? -1) + 1)
    }

    private mutating func write(_ text: String, at: Int, in message: String, of chat: String) {
        if gone.contains(chat) { return }
        guard let index = messages[chat]?.lastIndex(where: { $0.id == message }), let have = messages[chat]?[index].text.utf16.count, at <= have else {
            reload.insert(chat)
            return
        }
        // An answer only ever grows, so this one was overtaken by a copy that was loaded.
        if at + text.utf16.count <= have { return }
        if at < have {
            let was = messages[chat]![index].text
            messages[chat]![index].text = String(decoding: was.utf16.prefix(at), as: UTF16.self)
        }
        messages[chat]![index].text += text
    }
}

extension ServerState {
    /// All but the messages, which are saved chat by chat.
    struct Head: Codable, Sendable {
        var bots: [String: Wire.Bot], chats: [String: Wire.Chat], reload: Set<String>, old: Set<String>, gone: Set<String>, goneBots: Set<String>
    }
    var head: Head { Head(bots: bots, chats: chats, reload: reload, old: old, gone: gone, goneBots: goneBots) }

    init(_ head: Head, messages: [String: [Wire.Message]]) {
        (bots, chats, reload, old, gone, goneBots) = (head.bots, head.chats, head.reload, head.old, head.gone, head.goneBots)
        self.messages = messages
    }
}
