import Foundation
import Testing
@testable import Fenir

/// One bot with a task that works, its helper, one that asks, one that waits for others, one that is done, and a session.
final class Busy: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _did: [String] = []
    var did: [String] { lock.withLock { _did } }

    private func chat(_ id: String, _ title: String, active: Int, doing: String = "nothing", task: [String: Any]? = nil, n: Int = 5) -> [String: Any] {
        var chat: [String: Any] = ["id": id, "bot": "b", "kind": id == "c" ? "bot-chat" : task == nil ? "session" : "task", "n": n, "title": title, "created": 1, "active": active, "doing": doing]
        chat["task"] = task
        return chat
    }
    private func job(_ state: String, _ more: [String: Any] = [:]) -> [String: Any] { ["from": "c", "goal": "Find out", "state": state, "used": 100].merging(more) { $1 } }

    func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            into.yield(.began(status: 200, type: "text/event-stream"))
            into.yield(.bytes(Data("id: p1\ndata: {\"kind\":\"start\"}\n\n".utf8)))
        }
    }

    func ask(_ method: String, _ path: String, headers _: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        func answer(_ what: [String: Any], _ status: Int = 200) throws -> Heard { Heard(status: status, body: try JSONSerialization.data(withJSONObject: what)) }
        if method != "GET" { lock.withLock { _did.append("\(method) \(path) \(body.map { String(decoding: $0, as: UTF8.self) } ?? "")") } }
        switch (method, path) {
        case ("GET", "/v1/bots"): return try answer(["bots": [["id": "b", "n": 1, "name": "Kiko", "chat": "c", "created": 1, "instructions": "Helps with the garden.", "personality": "Calm.", "model": ["account": "a", "model": "m"]]]])
        case ("GET", "/v1/chats"):
            return try answer(["next": "older", "chats": [
                chat("c", "", active: 9), chat("s", "About the garden", active: 8), chat("works", "Compare pumps", active: 7, doing: "thinking", task: job("running", ["most": 500])),
                chat("helps", "One of them", active: 6, doing: "thinking", task: job("running", ["from": "works"])),
                chat("asks", "Order a pump", active: 5, doing: "asks", task: job("waiting", ["why": "approval"])), chat("waits", "Write it up", active: 4, task: job("queued", ["why": "others"])),
            ]])
        case ("GET", "/v1/chats/new"): return try answer(["chat": chat("new", "Found a pump", active: 10, task: job("done"))])
        case ("GET", "/v1/chats?before=older"): return try answer(["chats": [chat("s2", "About the car", active: 1)]])
        case ("GET", "/v1/chats/works/messages"): return try answer(["messages": [["id": "m", "chat": "works", "n": 5, "created": 2, "text": "Three so far.", "from": "model"]]])
        case ("POST", "/v1/tasks/works/stop"): return try answer([:])
        case ("POST", "/v1/tasks/waits/begin"): return try answer(["chat": chat("waits", "Write it up", active: 4, doing: "thinking", task: job("running"), n: 6)])
        case ("PATCH", "/v1/tasks/works"): return try answer(["chat": chat("works", "Compare pumps", active: 7, task: job("running"))])
        case ("PATCH", "/v1/chats/s"): return try answer(["error": "That name is too long."], 400)
        case ("DELETE", "/v1/chats/s"): return try answer([:])
        case ("GET", _) where path.hasPrefix("/v1/tasks?"):
            return try answer(["tasks": [chat("old", "Find a plumber", active: 2, task: job("done", ["last": "It is **Nord**."]))]])
        case ("GET", "/v1/profile"): return try answer(["text": "Call me Ana.\nI’m allergic to walnuts."])
        case ("PUT", "/v1/profile"): return try answer(["error": "This was changed on another device meanwhile. Nothing is overwritten."], 409)
        case ("GET", _) where path.hasPrefix("/v1/tokens?"):
            let today = Date.now.formatted(.iso8601.year().month().day()), before = Date.now.addingTimeInterval(-3 * 86400).formatted(.iso8601.year().month().day())
            func spent(_ day: String, _ purpose: String, _ input: Int, _ output: Int, _ unknown: Int = 0) -> [String: Any] {
                ["day": day, "account": purpose == "task" ? "chatgpt" : "a", "purpose": purpose, "totals": ["final": ["input": input, "output": output, "cached": input / 2], "estimated": ["input": unknown, "output": 0, "cached": NSNull()], "unknown": ["requests": unknown, "input": unknown * 800]],
                 "made": ["parts": ["results": input / 3, "tools": input / 5, "chat": input / 4, "memory": input / 50, "rules": input / 10], "split": input, "told": input, "thought": output / 4]]
            }
            return try answer(["days": [spent(today, "chat", 184_000, 9_200, 1), spent(before, "chat", 420_000, 15_000), spent(before, "task", 260_000, 31_000)]])
        case ("GET", "/v1/accounts"): return try answer(["accounts": [["id": "a", "kind": "address", "provider": "openai", "name": "At home", "address": "http://homeserver:11434", "models": ["qwen3:32b"], "share": ["limits": [], "fast": false]],
            ["id": "k", "kind": "key", "provider": "openrouter", "name": "OpenRouter", "key": "9f3a", "pending": ["key": "77aa", "why": "OpenRouter refused this key.", "again": NSNull()]]]])
        case ("GET", "/v1/chatgpt"): return try answer(["allowed": true, "signedIn": true, "others": false, "note": "OpenAI’s terms are for the person who pays for the plan."])
        case ("GET", "/v1/claude"): return try answer(["on": true, "signedIn": false, "note": "Anthropic’s terms are for the person who pays for the plan."])
        case ("GET", "/v1/web"): return try answer(["on": true, "service": "parallel", "limit": 50, "today": 2, "month": 40, "note": "Parallel gets what a bot searches for, and not who asked.", "owner": ["key": NSNull(), "searxng": "http://homeserver:8080", "firecrawl": NSNull(), "home": ["10.1.0.0/16"], "people": [["person": "p", "today": 2, "month": 31], ["person": "q", "today": 0, "month": 9]]]])
        case ("GET", "/v1/devices"): return try answer(["devices": [["id": "s", "device": "Ana’s iPhone", "created": 1, "seen": 1], ["id": "d", "device": "Firefox on Linux", "created": 1, "seen": 1_798_800_000_000], ["id": "e", "device": "Ana’s iPad", "created": 1, "seen": 1_798_000_000_000]]])
        case ("DELETE", "/v1/devices/d"): return try answer([:])
        case ("GET", "/v1/people"): return try answer(["people": [["id": "p", "name": "Ana", "role": "owner"], ["id": "q", "name": "Ben", "role": "member"]]])
        case ("GET", "/v1/invites"): return try answer(["invites": [["id": "i", "name": "Cleo", "role": "guest", "expires": 4_000_000_000_000]]])
        case ("POST", "/v1/invites"): return try answer(["id": "i", "code": "abc-1", "expires": 4_000_000_000_000])
        case ("GET", "/v1/models"):
            func model(_ id: String, _ name: String, _ efforts: [String]) -> [String: Any] { ["ref": ["account": "a", "model": id], "name": name, "accountName": "At home", "efforts": efforts, "effort": efforts.first ?? NSNull(), "fast": efforts.isEmpty ? NSNull() : ["costs": "price", "times": 2]] }
            return try answer(["models": [model("m", "Large one", ["low", "medium", "high"]), model("p", "Small one", [])], "problems": [], "loading": [], "pins": [["account": "a", "model": "p"]]])
        case ("GET", _) where path.hasPrefix("/v1/bots/b/memory"):
            func memory(_ id: String, _ text: String, _ basis: String) -> [String: Any] { ["id": id, "text": text, "basis": basis, "created": 1_798_800_000_000, "history": []] }
            return try answer(["memories": [memory("m1", "You are allergic to nuts.", "said"), memory("m2", "You water the tomatoes in the evening.", "noticed")]])
        case ("GET", _) where path.hasSuffix("/messages"): return try answer(["messages": []])
        default: return try answer(["error": "Not there."], 404)
        }
    }
}

@MainActor struct BesidesTests {
    private let busy = Busy()

    private func feed() async -> Feed { await Self.feed(busy) }
    static func feed(_ busy: Busy) async -> Feed {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let live = Live(me: Wire.Me(person: "ana", name: "Ana", role: "owner", session: "s"), asker: Asker(way: busy, secret: "x"), saves: Saves(person: "ana", in: folder))
        let feed = Feed(live: live, address: URL(string: "http://fenir.local")!)
        live.begin()
        await until("the lists are there") { feed.household.besides.count == 5 }
        return feed
    }

    @Test(.shows("task.find")) func whatGoesOnIsAtHomeAndWithItsBot() async throws {
        let feed = await feed(), home = feed.household
        defer { feed.live.end(forget: true) }
        // A helper belongs to its task, so it isn't at Home beside it.
        #expect(home.goingOn.map(\.id) == ["works", "asks", "waits"] && home.goingOn.map { $0.activity == .needsYou } == [false, true, false])
        #expect(home.needing == ["Kiko"], "what Home says first goes with what is below it")
        #expect(home.besides.first { $0.id == "waits" }?.why == "It waits for other tasks.")
        // What asks is there with its question, before anyone opens it.
        #expect(home.conversationsBeside.map(\.id) == ["asks"])
        let found = try await feed.tasks(of: "c", words: "plumber", more: false)
        #expect(found.found == ["old"] && !found.more && home.besides.first { $0.id == "old" }?.last == "It is Nord.")
    }

    @Test(.shows("bot.conversations")) func aTaskOrSessionIsAChatOfItsOwn() async throws {
        let feed = await feed(), model = AppModel(household: feed.household)
        defer { feed.live.end(forget: true) }
        #expect(feed.conversation("works") != nil)
        model.went(to: "works") // as the stage says it
        #expect(model.current == "works" && model.under("works") == "c" && model.currentBot == "c")
        await until("its messages are there") { model.conversation("works")?.messages.count == 1 }
        #expect(model.conversation("c")?.messages.isEmpty == true && model.conversation("works")?.beside?.title == "Compare pumps")
        #expect(try await feed.sessions(more: true) == false)
        #expect(feed.household.besides.filter { !$0.isTask }.map(\.title) == ["About the garden", "About the car"])
    }

    @Test(.shows("task.steer")) func aTaskDoesWhatThePersonSays() async throws {
        let feed = await feed()
        defer { feed.live.end(forget: true) }
        try await feed.act(.stop, on: "works")
        try await feed.act(.goWithout, on: "waits")
        try await feed.act(.allowMore, on: "works")
        try await feed.act(.noLimit, on: "works")
        #expect(busy.did.map { $0.trimmingCharacters(in: .whitespaces) } == ["POST /v1/tasks/works/stop", "POST /v1/tasks/waits/begin", "PATCH /v1/tasks/works {\"most\":2000500}", "PATCH /v1/tasks/works {\"most\":null}"])
        #expect(feed.household.besides.first { $0.id == "waits" }?.state == .running)
    }

    @Test(.shows("task.steer")) func oneThatIsBlockedBeginsToo() throws {
        func job(_ why: String) throws -> Wire.Job { try JSONDecoder().decode(Wire.Job.self, from: Data(#"{"from":"c","goal":"x","state":"failed","used":0,"why":"\#(why)"}"#.utf8)) }
        #expect(try job("before").canBegin && job("others").canBegin && !job("answer").canBegin)
    }

    @Test func aSessionGoesForGoodAndARefusalIsSaid() async throws {
        let feed = await feed()
        defer { feed.live.end(forget: true) }
        do {
            try await feed.act(.rename("x"), on: "s")
            Issue.record("it was refused")
        } catch { #expect(error.inWords == "That name is too long.") }
        try await feed.act(.delete, on: "s")
        #expect(!feed.household.besides.contains { $0.id == "s" })
    }

    @Test(.shows("notify.answer")) func aTapOnANotificationOpensItsChat() async throws {
        let feed = await feed(), model = AppModel(household: feed.household), stage = FakeStage()
        defer { feed.live.end(forget: true) }
        (stage.model, model.stage) = (model, stage)
        model.openTapped("c")
        #expect(model.current == "c")
        model.openTapped("works")
        #expect(model.current == "works")
        // One that began while the app was away isn't known here yet.
        model.openTapped("new")
        #expect(model.current == "works")
        await until("it is there") { model.current == "new" }
        #expect(model.conversation("new")?.beside?.title == "Found a pump" && stage.told.isEmpty)
        model.openTapped("gone")
        await until("it says so") { stage.told == ["Not there."] }
        #expect(model.current == "new")
    }

    @Test func aTapDoesNotTakeAwayWhereThePersonWent() async throws {
        let feed = await feed(), model = AppModel(household: feed.household), stage = FakeStage()
        defer { feed.live.end(forget: true) }
        (stage.model, model.stage) = (model, stage)
        model.openTapped("new")
        model.open("c") // meanwhile
        await until("it is known") { feed.household.besides.contains { $0.id == "new" } }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.current == "c")
    }
}
