import Foundation

/// What the server says about bots and chats: the part of Fenir's `packages/protocol/src/app.ts` that this app shows.
///
/// A newer server can say more than this app knows. Fields it doesn't know are skipped, a word it doesn't know becomes
/// the calmest one that it does, and a whole thing it can't show is left out. Times are milliseconds since 1970.
enum Wire {
    struct ModelRef: Codable, Equatable, Hashable, Sendable {
        var account: String
        var model: String
    }

    struct Choice: Codable, Equatable, Sendable {
        var account: String
        var model: String
        var effort: String?
        var fast: Bool?
    }

    struct Look: Codable, Equatable, Sendable {
        var shape: String
        var color: String?
    }

    struct Picture: Codable, Equatable, Sendable {
        var id: String
        var moves: Bool?
        /// "#rrggbb", which is there before the picture is.
        var color: String?
    }

    /// `n` rises with every change in the person's account, so of two copies the one with the higher `n` is newer.
    struct Bot: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var n: Int
        var name: String
        var model: Choice?
        /// Its Bot Chat, the one that keeps going.
        var chat: String
        var created: Int?
        var personality: String?
        var instructions: String?
        var face: Look?
        var picture: Picture?
        var notices: Bool?
        var web: Bool?
        var browser: Bool?
        var commands: String?
        var taskModel: Choice?
    }

    struct Chat: Codable, Equatable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable { case botChat = "bot-chat", session, task }
        enum Doing: String, Codable, Sendable { case nothing, thinking, writing, asks }

        var id: String
        var bot: String
        var kind: Kind
        var n: Int
        var title: String
        var model: Choice?
        var created: Int
        var active: Int
        @Calm var doing: Doing = .nothing
        var ended: String?
        /// Up to which the person has read, on any of their devices.
        var read: Int?
        /// When the last answer that ended began. One after `read` is unread.
        var answered: Int?
        var waiting: [Waiting]?
        var task: Job?
    }

    /// A message that isn't in its chat yet.
    struct Waiting: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var text: String
        var how: String
        /// It goes only when the person says so.
        var held: Bool?
        var created: Int
        var files: [File]?
    }

    /// What a task is about and how far it is.
    struct Job: Codable, Equatable, Sendable {
        enum State: String, Codable, Sendable { case queued, running, waiting, done, partly, failed, stopped }
        var from: String
        var goal: String
        var state: State
        var why: String?
        var until: Int?
        var most: Int?
        var used: Int
        var ended: Int?
        var last: String?
        var group: String?
        var waits: [String]?
        var schedule: String?
    }

    /// As its message shows it. Without an ID it was deleted, and only its name is left.
    struct File: Codable, Equatable, Sendable {
        var id: String?
        var name: String
        var type: String?
        var size: Int?
        var state: String
        var problem: String?
        var wide: Int?
        var high: Int?
        /// The person spoke it into Fenir.
        var voice: Bool?
    }

    struct Message: Codable, Equatable, Identifiable, Sendable {
        enum From: String, Codable, Sendable { case person, model, fenir }
        enum State: String, Codable, Sendable { case writing, done, steered, tooLong = "too-long", stopped, interrupted, failed }

        var id: String
        var chat: String
        var n: Int
        /// No two in a chat have the same, so it orders them.
        var created: Int
        var text: String
        var from: From
        var files: [File]?
        /// What Fenir itself says in a chat. Nil also for one that only a newer server knows.
        var card: Card?
        var model: ModelRef?
        /// Only of an answer.
        var state: State?
        var problem: String?
        var until: Int?
        @Familiar var did: [Did] = []
        var work: Work?
        /// Where in `text` each thing that the bot said begins. The last one that is there is the answer.
        var said: [Int]?
    }

    /// Which kind it is, and what most of them have.
    struct Card: Codable, Equatable, Sendable {
        var kind: String
        var title: String?
        var task: String?
        var state: String?
        var why: String?
        var due: Int?
        var zone: String?
        var again: Bool?
    }

    struct Work: Codable, Equatable, Sendable {
        struct Tool: Codable, Equatable, Sendable { var tool: String; var times: Int }
        struct Now: Codable, Equatable, Sendable { var tool: String?; var of: String?; var started: Int }
        var tools: [Tool]
        var thought: Int?
        var ms: Int
        var now: Now?
    }

    /// What a bot did beside answering.
    enum Did: Codable, Equatable, Sendable {
        case approval(Approval), command(Command), task(Task), web(Web), made(Made)

        /// It asks before it does something.
        struct Approval: Codable, Equatable, Identifiable, Sendable {
            var kind = "approval"
            var id: String
            /// "command", "site", "doubt", "resume" or "file".
            var of: String
            /// What it is for, such as the exact command.
            var value: String
            var title: String
            /// The kinds of yes there are.
            var may: [String]
            var command: String?
            /// "open" until the person or the time has answered.
            var answer: String
        }
        struct Command: Codable, Equatable, Identifiable, Sendable {
            struct Output: Codable, Equatable, Sendable { var head: String; var tail: String; var bytes: Int }
            var kind = "command"
            var id: String
            /// Nil once it was forgotten.
            var text: String?
            var boxed: Bool?
            var state: String
            var code: Int?
            var why: String?
            var output: Output?
        }
        struct Task: Codable, Equatable, Sendable {
            var kind = "task"
            var task: String
            var title: String
            var state: String
        }
        struct Web: Codable, Equatable, Sendable {
            struct Search: Codable, Equatable, Sendable { var words: String? }
            struct Page: Codable, Equatable, Sendable { var title: String; var address: String }
            var kind = "web"
            var searches: [Search]
            var pages: [Page]
        }
        struct Made: Codable, Equatable, Sendable {
            var kind = "made"
            var file: String
            var name: String?
            var size: Int
            var source: String?
        }

        struct Unfamiliar: Error {}

        init(from decoder: any Decoder) throws {
            struct Kind: Decodable { var kind: String }
            switch try Kind(from: decoder).kind {
            case "approval": self = .approval(try .init(from: decoder))
            case "command": self = .command(try .init(from: decoder))
            case "task": self = .task(try .init(from: decoder))
            case "web": self = .web(try .init(from: decoder))
            case "made": self = .made(try .init(from: decoder))
            default: throw Unfamiliar()
            }
        }

        func encode(to encoder: any Encoder) throws {
            switch self {
            case .approval(let it): try it.encode(to: encoder)
            case .command(let it): try it.encode(to: encoder)
            case .task(let it): try it.encode(to: encoder)
            case .web(let it): try it.encode(to: encoder)
            case .made(let it): try it.encode(to: encoder)
            }
        }
    }

    enum Update: Equatable, Sendable {
        /// Connected from now on. Load the lists.
        case start
        /// The place in the list isn't known there. Load everything again.
        case startOver
        /// Too much has changed to send it all.
        case farBehind(gone: [String], bots: [String])
        case bot(Bot)
        case botGone(String)
        case chat(Chat)
        case message(Message)
        /// Goes into the message's text at `at`, counted in UTF-16 as JavaScript does, in place of all that was there and after.
        case text(chat: String, message: String, at: Int, text: String)
        case gone(chat: String)
        /// Ask for it again.
        case changed(String)
    }
}

extension Wire.Update: Decodable {
    /// One that only a newer server sends.
    struct Unfamiliar: Error {}
    private enum Key: CodingKey { case kind, gone, bots, bot, chat, message, at, text, what, from }

    init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: Key.self)
        switch try all.decode(String.self, forKey: .kind) {
        case "start": self = .start
        case "start-over": self = .startOver
        case "far-behind": self = .farBehind(gone: try all.decode([String].self, forKey: .gone), bots: try all.decodeIfPresent([String].self, forKey: .bots) ?? [])
        case "bot": self = .bot(try all.decode(Wire.Bot.self, forKey: .bot))
        case "bot-gone": self = .botGone(try all.decode(String.self, forKey: .bot))
        case "chat":
            let kind = try all.nestedContainer(keyedBy: Key.self, forKey: .chat).decode(String.self, forKey: .kind)
            guard Wire.Chat.Kind(rawValue: kind) != nil else { throw Unfamiliar() }
            self = .chat(try all.decode(Wire.Chat.self, forKey: .chat))
        case "message":
            let from = try all.nestedContainer(keyedBy: Key.self, forKey: .message).decode(String.self, forKey: .from)
            guard Wire.Message.From(rawValue: from) != nil else { throw Unfamiliar() }
            self = .message(try all.decode(Wire.Message.self, forKey: .message))
        case "text":
            self = .text(chat: try all.decode(String.self, forKey: .chat), message: try all.decode(String.self, forKey: .message),
                         at: try all.decode(Int.self, forKey: .at), text: try all.decode(String.self, forKey: .text))
        case "gone": self = .gone(chat: try all.decode(String.self, forKey: .chat))
        case "changed": self = .changed(try all.decode(String.self, forKey: .what))
        default: throw Unfamiliar()
        }
    }
}

/// A word that only a newer server knows becomes `nothing`.
@propertyWrapper struct Calm: Codable, Equatable, Sendable {
    var wrappedValue: Wire.Chat.Doing
    init(wrappedValue: Wire.Chat.Doing) { self.wrappedValue = wrappedValue }
    init(from decoder: any Decoder) throws {
        wrappedValue = Wire.Chat.Doing(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .nothing
    }
    func encode(to encoder: any Encoder) throws {
        var one = encoder.singleValueContainer()
        try one.encode(wrappedValue)
    }
}

/// Without those that only a newer server knows.
@propertyWrapper struct Familiar: Codable, Equatable, Sendable {
    private struct One: Decodable {
        var it: Wire.Did?
        init(from decoder: any Decoder) throws {
            do { it = try Wire.Did(from: decoder) } catch is Wire.Did.Unfamiliar { it = nil }
        }
    }
    var wrappedValue: [Wire.Did]
    init(wrappedValue: [Wire.Did]) { self.wrappedValue = wrappedValue }
    init(from decoder: any Decoder) throws { wrappedValue = try decoder.singleValueContainer().decode([One].self).compactMap(\.it) }
    func encode(to encoder: any Encoder) throws {
        var one = encoder.singleValueContainer()
        try one.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// An answer that did nothing else doesn't say so.
    func decode(_: Familiar.Type, forKey key: Key) throws -> Familiar {
        try decodeIfPresent(Familiar.self, forKey: key) ?? Familiar(wrappedValue: [])
    }
}

/// The answers of the server, by what is in them.
extension Wire {
    struct House: Decodable { var setUp: Bool }
    struct SignedIn: Decodable { var person: String; var session: String; var secret: String }
    struct Me: Codable, Equatable, Sendable { var person: String; var name: String; var role: String; var session: String }
    struct Bots: Decodable { var bots: [Bot] }
    struct Chats: Decodable { var chats: [Chat]; var next: String? }
    struct Messages: Decodable { var messages: [Message]; var next: String? }
    struct OneChat: Decodable { var chat: Chat }
    struct OneMessage: Decodable { var message: Message }
    /// Without a message, it waits on the server.
    struct Sent: Decodable { var message: Message?; var chat: Chat? }
}
