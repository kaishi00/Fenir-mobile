import Foundation
import Testing
@testable import Fenir

/// What a person sets for a bot and what it remembers, as it goes to Fenir.
@MainActor struct CaringTests {
    private func json(_ change: BotChange) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(change), as: UTF8.self)
    }

    @Test(.shows("bot.make")) func onlyWhatChangedIsSent() throws {
        #expect(try json(BotChange(name: "Kiko")) == #"{"name":"Kiko"}"#)
        #expect(try json(BotChange(instructions: "Cook", was: .init(instructions: ""))) == #"{"instructions":"Cook","was":{"instructions":""}}"#)
        #expect(try json(BotChange(notices: false)) == #"{"notices":false}"#)
    }

    /// Nothing and "that of its chat" are two things.
    @Test(.shows("models.tasks")) func aTasksModelCanBeTakenAway() throws {
        #expect(try json(BotChange(taskModel: .some(nil))) == #"{"taskModel":null}"#)
        #expect(try json(BotChange(taskModel: ModelChoice(account: "a", model: "m"))) == #"{"taskModel":{"account":"a","model":"m"}}"#)
        #expect(try json(BotChange()) == "{}")
    }

    @Test(.shows("models.effort", "models.pins")) func aChoiceHoldsOnlyWhatTheModelHas() {
        let one = Wire.Offered(ref: .init(account: "a", model: "m"), name: "One", accountName: "A", efforts: ["low", "high"], effort: "low", fast: .init(costs: "plan"))
        let plain = Wire.Offered(ref: .init(account: "a", model: "p"), name: "Plain", accountName: "A", efforts: [])
        #expect(one.with(effort: "high", fast: true) == ModelChoice(account: "a", model: "m", effort: "high", fast: true))
        // What it does by itself is no choice, so a change at its provider counts here too.
        #expect(one.with(effort: "low", fast: false) == ModelChoice(account: "a", model: "m"))
        #expect(plain.choice(like: one.with(effort: "high", fast: true)) == ModelChoice(account: "a", model: "p"))
        let models = Wire.Models(models: [one, plain], problems: [], loading: [], pins: [one.with(effort: "high", fast: false)])
        #expect(models.pin(of: one)?.effort == "high" && models.pin(of: plain) == nil && models.name(of: ModelChoice(account: "x", model: "gone")) == "gone")
    }
}

/// Three bots, as their server has them.
private final class Three: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _order: [String] = [], _did: [String] = [], _holds = false, _refuses = false
    var did: [String] { lock.withLock { _did } }
    var holds: Bool { get { lock.withLock { _holds } } set { lock.withLock { _holds = newValue } } }
    var refuses: Bool { get { lock.withLock { _refuses } } set { lock.withLock { _refuses = newValue } } }

    func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            into.yield(.began(status: 200, type: "text/event-stream"))
            into.yield(.bytes(Data("id: p1\ndata: {\"kind\":\"start\"}\n\n".utf8)))
        }
    }
    func ask(_ method: String, _ path: String, headers _: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        func answer(_ what: [String: Any], _ status: Int = 200) throws -> Heard { Heard(status: status, body: try JSONSerialization.data(withJSONObject: what)) }
        func bots() -> [String: Any] {
            lock.withLock {
                ["bots": ["a", "b", "c"].enumerated().map { at, id in
                    var bot: [String: Any] = ["id": id, "n": _did.count + 1, "name": id.uppercased(), "chat": "chat-\(id)", "created": at]
                    bot["place"] = _order.firstIndex(of: id)
                    return bot
                }]
            }
        }
        switch (method, path) {
        case ("GET", "/v1/bots"): return try answer(bots())
        case ("GET", "/v1/chats"): return try answer(["chats": []])
        case ("PUT", "/v1/bots/order"):
            let wanted = try JSONDecoder().decode([String: [String]].self, from: body ?? Data())["bots"] ?? []
            lock.withLock { _did.append(wanted.joined()) }
            while holds { try? await Task.sleep(for: .milliseconds(5)) }
            if refuses { return try answer(["error": "Not now."], 503) }
            lock.withLock { _order = wanted }
            return try answer(bots())
        default: return try answer(["error": "Not there."], 404)
        }
    }
}

@MainActor struct BotOrderTests {
    private func bot(_ id: String, _ created: Int, _ place: Int? = nil) -> Wire.Bot { Wire.Bot(id: id, n: 1, name: id, chat: "chat-\(id)", created: created, place: place) }

    @Test(.shows("bot.order")) func aNewOneComesLast() {
        let all = [bot("new", 9), bot("first", 5, 0), bot("second", 1, 1), bot("old", 2)]
        #expect(Wire.Bot.inOrder(all).map(\.id) == ["first", "second", "old", "new"])
        #expect(Wire.Bot.inOrder(all, wanted: ["old", "second", "first"]).map(\.id) == ["old", "second", "first", "new"])
    }

    @Test(.shows("bot.order")) func itShowsAtOnceTheLastOneCountsAndNoneIsLeftForTheNextPerson() async throws {
        let way = Three(), folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let live = Live(me: Wire.Me(person: "ana", name: "Ana", role: "owner", session: "s"), asker: Asker(way: way, secret: "x"), saves: Saves(person: "ana", in: folder))
        let feed = Feed(live: live, address: URL(string: "http://fenir.local")!)
        defer { live.end(forget: true) }
        func shown() -> String { feed.household.conversations.map(\.bot.name).joined() }
        live.begin()
        await until("the bots are there") { shown() == "ABC" }
        way.holds = true
        func order(_ order: String) -> Task<Void, any Error> { Task { try await feed.order(order.map { "chat-\($0)" }) } }
        let first = order("cab")
        await until("it is on its way") { way.did == ["cab"] && shown() == "CAB" }
        let second = order("bca")
        await until("the next one shows, and waits") { shown() == "BCA" }
        let orders = [first, second, order("cba")]
        await until("the last one shows, before Fenir has it") { shown() == "CBA" && way.did == ["cab"] }
        way.holds = false
        for order in orders { try await order.value }
        #expect(way.did == ["cab", "cba"] && shown() == "CBA", "the one between never went out")
        way.refuses = true
        await #expect(throws: Refused.self) { try await feed.order(["chat-a", "chat-b", "chat-c"]) }
        #expect(shown() == "CBA", "it is back as Fenir has it")
        // One that failed says nothing once the person has another.
        way.holds = true
        let passed = order("acb")
        await until("the first is on its way") { way.did.count == 4 && shown() == "ACB" }
        let newer = order("cab")
        await until("the newer one shows") { shown() == "CAB" }
        way.holds = false
        try await passed.value
        await #expect(throws: Refused.self) { try await newer.value }
        // None goes out after the person signed out.
        way.holds = true
        let failed = order("abc")
        await until("it is on its way") { way.did.count == 6 }
        let last = order("bac")
        await until("the other one shows") { shown() == "BAC" }
        live.end(forget: true)
        // Ben signs in on the same phone while it is still on its way.
        let bens = Live(me: Wire.Me(person: "ben", name: "Ben", role: "member", session: "t"), asker: Asker(way: way, secret: "y"), saves: Saves(person: "ben", in: folder))
        let ben = Feed(live: bens, address: URL(string: "http://fenir.local")!)
        defer { bens.end(forget: true) }
        bens.begin()
        await until("Ben's are there") { ben.household.conversations.count == 3 }
        (way.refuses, way.holds) = (false, false)
        try? await failed.value
        try await last.value
        #expect(way.did.count == 6, "Ana's last one never goes out")
        #expect(ben.household.conversations.map(\.bot.name).joined() == "CBA", "and what came late for Ana changes nothing for Ben")
    }
}
