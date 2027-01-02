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
        /// Where the person put it among their bots. Nil where they never did.
        var place: Int?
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
        /// It waits for others, or never began because of one. The person can have it begin all the same.
        var canBegin: Bool { why == "others" || why == "before" }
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
        /// Of one that never began: what it still needs. An older server doesn't say, and can't begin it after all.
        var needs: [String]?
        /// It never began, and now it could.
        var can: Bool?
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
        var heard: Heard?
    }

    /// What is said in a recording. `through`: how much of it is written out, of 100.
    struct Heard: Codable, Equatable, Sendable {
        var state: String
        var through: Int?
        var language: String?
        var problem: String?
    }

    /// One of the person's files, as they have it. `has`: how many of its bytes are there.
    struct Kept: Codable, Equatable, Sendable {
        var id: String
        var size: Int
        var has: Int
        var state: String
        var problem: String?
        var words: String?
        var heard: Heard?
    }
    struct OneFile: Decodable { var file: Kept }
    /// Whether what is said gets written out on this Fenir.
    struct Hearing: Decodable { var on: Bool }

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
        /// The answer that was still being written when Fenir said this. An older server doesn't say.
        var during: String?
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
        /// Of a reminder that came: nil once what it came from is gone.
        var schedule: String?
        /// How many times before it were left out, since Fenir was off.
        var more: Int?
        /// When the person marked it so.
        var done: Int?
        /// Its bot says what came of it, once all that it started have ended.
        var then: Bool?
        /// What came of a scheduled task, which the person wanted here. An older server doesn't say.
        var result: Bool?
        /// Those that a task made.
        var files: [Did.Made]?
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
        case approval(Approval), command(Command), task(Task), web(Web), made(Made), schedule(Planning)

        /// It asks before it does something.
        struct Approval: Codable, Equatable, Identifiable, Sendable {
            var kind = "approval"
            var id: String
            /// "command", "site", "doubt" and others, see `Fenir.Approval.Of`. A newer server may have more.
            var of: String
            /// What it is for, such as the exact command.
            var value: String
            var title: String
            /// The kinds of yes there are.
            var may: [String]
            var command: String?
            /// It changes only its own folder.
            var boxed: Bool?
            /// It can also reach every site outside the home.
            var web: Bool?
            /// The bot that it does this for, if it isn't for the person.
            var giver: String?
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
            /// Where else than on Fenir's own computer.
            var machine: String?
            var sites: [String]?
            /// It could reach any public site.
            var web: Bool?
            /// "saved" or "lost": all of a long output.
            var rest: String?
            var stopping: Bool?
        }
        struct Task: Codable, Equatable, Sendable {
            var kind = "task"
            var task: String
            var title: String
            var state: String
            /// An older server doesn't say.
            var why: String?
            /// See Job.
            var can: Bool?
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
        /// A reminder or a scheduled task that it set or changed, or would like to.
        struct Planning: Codable, Equatable, Sendable {
            var kind = "schedule"
            var schedule: Schedule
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
            case "schedule": self = .schedule(try .init(from: decoder))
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
            case .schedule(let it): try it.encode(to: encoder)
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

/// Reminders and scheduled tasks: Fenir's `packages/protocol/src/schedules.ts`. The server works out each moment.
extension Wire {
    /// With it a schedule starts a task each time, and its words say what that is to do.
    struct Errand: Codable, Equatable, Sendable {
        var title: String
        /// Where what came of it goes: "inbox", "chat", "bot-chat" or "history".
        var to: String
        /// What the bot does with it then. Nil: nothing.
        var act: String?
        /// When the person hears of it: "always", "news" or "once".
        var tell: String
        /// Nil for the one the bot has by then.
        var model: Choice?
    }
    struct Repeat: Codable, Equatable, Hashable, Sendable {
        /// "minute", "day", "week", "month" or "year".
        var unit: String
        var every: Int
        /// 1 for Monday.
        var days: [Int]?
        /// With "month": the first to the fourth of the one day in `days`, or -1 for the last.
        var nth: Int?
        /// The last day it can come, such as 2027-01-08.
        var until: String?
    }
    /// What a person or a bot sets. `at`: as a clock there shows it, such as 2027-01-08T15:00.
    struct Planned: Codable, Equatable, Sendable {
        var words: String
        var at: String
        /// Nil: the person's own, wherever that is by then.
        var zone: String?
        var `repeat`: Repeat?
        /// What happens if Fenir was off: "once" or "skip".
        var missed: String
        /// Nil for a reminder.
        var job: Errand?
    }
    struct Schedule: Codable, Equatable, Identifiable, Sendable {
        struct Wish: Codable, Equatable, Sendable {
            /// "change", "cancel", "pause" or "resume".
            var what: String
            var set: Planned?
        }
        var id: String
        var bot: String
        var chat: String
        var words: String
        var at: String
        /// By which `at` goes now. `own`: that is the person's own.
        var zone: String
        var own: Bool
        var `repeat`: Repeat?
        var missed: String
        var job: Errand?
        /// "proposed" counts once the person agrees. Else "on", "paused", "over", "canceled" or "declined".
        var state: String
        /// Goes up with each change.
        var version: Int
        /// When it comes next, also after it was put off.
        var next: Int?
        /// A bot changed it, and that can be taken back.
        var undo: Bool
        /// What a bot would like to do with it, which counts only once the person agrees.
        var wants: Wish?
        var last: Coming?

        var planned: Planned { Planned(words: words, at: at, zone: zone, repeat: `repeat`, missed: missed, job: job) }
        var asks: Bool { state == "proposed" || wants != nil }
        var isStill: Bool { ["on", "paused", "proposed"].contains(state) }
    }
    /// One time that it came, or was left out. `due`: when it was meant for.
    struct Coming: Codable, Equatable, Identifiable, Sendable {
        struct Run: Codable, Equatable, Sendable {
            /// Its chat. Nil once that is deleted.
            var task: String?
            /// How it came out: "done", "partly", "failed", "stopped" or "nothing". Nil until then.
            var how: String?
            var used: Int
            /// The schedule was changed while it ran, which it still did as before.
            var old: Bool
            /// The person had it done then, beside its times.
            var tried: Bool
        }
        var due: Int
        var state: String
        var more: Int
        var done: Int?
        var run: Run?
        var id: Int { due }
    }
    /// `own`: the person's time zone. `here`: that of the device they wrote from last, if it is another one and they haven't said yet that theirs stays.
    struct Zones: Codable, Equatable, Sendable { var own: String?; var here: String? }
    /// `fails`: after how many failures in a row a scheduled task is paused. Nil: never.
    struct Schedules: Codable, Equatable, Sendable { var schedules: [Schedule]; var zone: Zones; var fails: Int? }
    struct OneSchedule: Decodable { var schedule: Schedule }
    /// `used`: about how many tokens it took in the last 30 days.
    struct ScheduleAndAll: Decodable, Equatable, Sendable { var schedule: Schedule; var comings: [Coming]; var used: Int }
    struct NewZones: Decodable { var zone: Zones }
    struct Fails: Decodable { var fails: Int? }
    /// What came of a run. `chat`: the run itself. `said`: the first of its bot's last words.
    struct Arrived: Codable, Equatable, Identifiable, Sendable {
        var schedule: String
        var due: Int
        var chat: Chat
        var said: String
        var id: String { chat.id }
    }
    /// `next`: what to ask before for older ones.
    struct Inbox: Codable, Equatable, Sendable { var runs: [Arrived]; var next: String? }
}

/// The answers of the server, by what is in them.
extension Wire {
    /// `key`, `port`: who the server is, and where its encrypted way is open at the same address. Both are null while that opens.
    struct House: Decodable {
        var setUp: Bool
        var key: String?
        var port: Int?
    }
    /// How it is reached from elsewhere, as its owner chose.
    struct Away: Decodable, Sendable { var key: String?; var relay: String?; var address: String?; var at: [String]? }
    struct SignedIn: Decodable { var person: String; var session: String; var secret: String }
    struct Me: Codable, Equatable, Sendable { var person: String; var name: String; var role: String; var session: String }
    /// Where someone is signed in. `seen`: when it was used last.
    struct Device: Decodable, Equatable, Identifiable, Sendable { var id: String; var device: String; var seen: Int }
    struct Devices: Decodable { var devices: [Device] }
    struct Someone: Decodable, Equatable, Identifiable, Sendable { var id: String; var name: String; var role: String }
    struct People: Decodable { var people: [Someone] }
    struct Invite: Decodable, Equatable, Identifiable, Sendable { var id: String; var name: String; var role: String; var expires: Int }
    struct Invites: Decodable { var invites: [Invite] }
    struct NewInvite: Decodable { var id: String; var code: String; var expires: Int }
    struct Profile: Decodable { var text: String }
    /// What requests to models took on one day, with one account and for one purpose.
    struct Spent: Decodable, Equatable, Sendable {
        struct Amount: Decodable, Equatable, Sendable { var input = 0; var output = 0; var cached: Int? }
        struct Unknown: Decodable, Equatable, Sendable { var requests = 0; var input = 0 }
        struct Totals: Decodable, Equatable, Sendable { var final = Amount(); var estimated = Amount(); var unknown = Unknown() }
        struct Made: Decodable, Equatable, Sendable { var parts: [String: Int] = [:]; var split = 0; var told = 0; var thought = 0 }
        var day: String
        var account: String
        var purpose: String
        var totals: Totals
        var made: Made?
    }
    struct SpentDays: Decodable { var days: [Spent] }
    /// Where models come from: a key at a provider, or an address of the household's own.
    struct ModelAccount: Decodable, Equatable, Identifiable, Sendable {
        /// A new key that isn't used yet. `again`: when Fenir tries it next, or nil if the provider refused it.
        struct Pending: Decodable, Equatable, Sendable { var key: String; var why: String; var again: Int? }
        /// Others here may use it.
        struct Share: Decodable, Equatable, Sendable { var fast: Bool? }
        var id: String
        var kind: String?
        var provider: String?
        var name: String
        var address: String?
        /// Only how it ends. Empty if it is too short to show any of it.
        var key: String?
        var models: [String]?
        var pending: Pending?
        var share: Share?
    }
    struct OneModelAccount: Decodable { var account: ModelAccount }
    /// A person's own ChatGPT plan. `others`: whether people besides the owner may use theirs.
    struct ChatGPTPlan: Decodable, Equatable, Sendable { var allowed: Bool; var signedIn: Bool; var others: Bool; var note: String }
    /// A person's own Claude plan, in Claude Code on Fenir's computer. `on`: whether people here may use theirs.
    struct ClaudePlan: Decodable, Equatable, Sendable { var on: Bool; var signedIn: Bool; var note: String }
    /// What Claude Code says while someone signs in to it.
    struct ClaudeSays: Decodable, Equatable, Sendable { var id: String?; var said: String?; var open: Bool?; var signedIn: Bool? }
    struct SignInPage: Decodable { var url: String }
    /// What the server adds after signing out, such as what it couldn't tell the provider.
    struct Left: Decodable { var note: String? }
    /// How bots use the web, for everyone here.
    struct Web: Decodable, Equatable, Sendable {
        struct Counted: Decodable, Equatable, Sendable { var person: String; var today: Int; var month: Int }
        struct Owner: Decodable, Equatable, Sendable { var key: String?; var searxng: String?; var firecrawl: String?; var home: [String]; var people: [Counted] }
        var on: Bool
        var service: String
        var limit: Int?
        var today: Int
        var month: Int
        var note: String
        /// Only for the owner.
        var owner: Owner?
    }
    struct ModelAccounts: Decodable { var accounts: [ModelAccount] }
    struct Bots: Decodable { var bots: [Bot] }
    struct Chats: Decodable { var chats: [Chat]; var next: String? }
    struct Tasks: Decodable { var tasks: [Chat]; var next: String? }
    struct Messages: Decodable { var messages: [Message]; var next: String? }
    struct OneBot: Decodable { var bot: Bot }
    /// A model that can be chosen. `efforts`: how much it can think, the least first. `effort`: what it does by itself.
    struct Offered: Decodable, Equatable, Sendable {
        struct Ref: Codable, Equatable, Sendable { var account: String; var model: String }
        struct Fast: Codable, Equatable, Sendable { var costs: String; var times: Double? }
        var ref: Ref
        var name: String
        var accountName: String
        /// Who shares it with the person.
        var from: String?
        var efforts: [String]
        var guessed: Bool?
        var effort: String?
        var fast: Fast?
    }
    struct Models: Decodable, Equatable, Sendable {
        struct Problem: Decodable, Equatable, Sendable { var account: String; var why: String }
        var models: [Offered]
        var problems: [Problem]
        var loading: [String]
        var pins: [Choice]
    }
    struct Pins: Decodable { var pins: [Choice] }
    struct Memory: Decodable, Equatable, Identifiable, Sendable {
        struct Before: Decodable, Equatable, Sendable { var text: String; var created: Int; var replaced: Int }
        /// A page or a file that it is from.
        struct Source: Decodable, Equatable, Sendable { var kind: String; var name: String? }
        var id: String
        var text: String
        var basis: String
        var created: Int
        var applies: String?
        var source: Source?
        var history: [Before]
    }
    struct Memories: Decodable { var memories: [Memory]; var next: String? }
    struct OneMemory: Decodable { var memory: Memory }
    struct ForgetPlaces: Decodable, Equatable, Sendable {
        struct Place: Decodable, Equatable, Sendable { var chat: String; var message: String; var start: Int; var length: Int; var text: String }
        struct File: Decodable, Equatable, Sendable { var id: String; var name: String }
        var places: [Place]
        var texts: [String]
        var files: [File]
    }
    struct Forgotten: Decodable { var forget: String; var until: Int? }
    struct OneChat: Decodable { var chat: Chat }
    struct OneMessage: Decodable { var message: Message }
    /// Without a message, it waits on the server.
    struct Sent: Decodable { var message: Message?; var chat: Chat? }
}
