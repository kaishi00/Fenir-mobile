import Foundation
import Testing
@testable import Fenir

/// A bot that is writing, and what waits for it.
private final class Waiting: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _did: [String] = [], _waiting: [[String: Any]] = [], _silent = 0, _busy = 0, _refuses = false
    private let writes: Bool
    init(writes: Bool = true, waiting: [[String: Any]] = []) { (self.writes, _waiting) = (writes, waiting) }
    var did: [String] { lock.withLock { _did } }
    /// How many more requests get no answer.
    var silent: Int { get { lock.withLock { _silent } } set { lock.withLock { _silent = newValue } } }
    /// How many more are told that it is too busy, after it did what was asked.
    var busy: Int { get { lock.withLock { _busy } } set { lock.withLock { _busy = newValue } } }
    var refuses: Bool { get { lock.withLock { _refuses } } set { lock.withLock { _refuses = newValue } } }

    private var chat: [String: Any] { ["id": "c", "bot": "b", "kind": "bot-chat", "n": 5 + _did.count, "title": "", "created": 1, "active": 9, "doing": writes ? "writing" : "nothing", "waiting": _waiting] }
    func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            into.yield(.began(status: 200, type: "text/event-stream"))
            into.yield(.bytes(Data("id: p1\ndata: {\"kind\":\"start\"}\n\n".utf8)))
        }
    }
    func ask(_ method: String, _ path: String, headers _: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        func answer(_ what: [String: Any], _ status: Int = 200) throws -> Heard { Heard(status: status, body: try JSONSerialization.data(withJSONObject: what)) }
        if path.hasSuffix("/read") { return try answer(["error": "Not here."], 404) }
        return try lock.withLock {
            let what = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            switch (method, path) {
            case ("GET", "/v1/bots"): return try answer(["bots": [["id": "b", "n": 1, "name": "Kiko", "chat": "c", "created": 1]]])
            case ("GET", "/v1/chats"): return try answer(["chats": [chat]])
            case ("GET", "/v1/chats/c/messages"):
                return try answer(["messages": [["id": "m", "chat": "c", "n": 5, "created": 2, "text": "So far", "from": "model", "state": writes ? "writing" : "done", "model": ["account": "a", "model": "m"]]]])
            case ("POST", "/v1/chats/c/messages"):
                _did.append("\(what["text"] ?? "") \(what["how"] ?? "-") \(what["answer"] ?? "-")")
                if what["how"] as? String == "queue" {
                    _waiting.append(["id": what["id"]!, "text": what["text"]!, "how": "queue", "created": 9])
                    return try answer(["waiting": _waiting.last!, "chat": chat])
                }
                return try answer(["message": ["id": what["id"]!, "chat": "c", "n": 20 + _did.count, "created": 20 + _did.count, "text": what["text"]!, "from": "person"]])
            case ("PATCH", _), ("DELETE", _):
                _did.append("\(method) \(path.replacing("/v1/chats/c/waiting/", with: "")) \(what["how"] ?? "-") \(what["answer"] ?? "-")")
                if _refuses { return try answer(["error": "It is in the chat already."], 404) }
                let id = path.split(separator: "/").last!.split(separator: "?")[0]
                _waiting.removeAll { $0["id"] as? String == String(id) }
                if _silent > 0 {
                    _silent -= 1
                    throw NoAnswer()
                }
                if _busy > 0 {
                    _busy -= 1
                    return try answer(["error": "Too busy."], 503)
                }
                return try answer(["chat": chat])
            default: return try answer(["error": "Not there."], 404)
            }
        }
    }
}

@MainActor struct SendingTests {
    private func feed(_ way: Waiting) async throws -> (Feed, Conversation) {
        var pace = Live.Pace()
        pace.send = [.milliseconds(5)]
        let live = Live(me: Wire.Me(person: "ana", name: "Ana", role: "owner", session: "s"), asker: Asker(way: way, secret: "x"), saves: Saves(person: "ana", in: .temporaryDirectory.appending(path: UUID().uuidString)), pace: pace)
        let feed = Feed(live: live, address: URL(string: "http://fenir.local")!)
        live.begin()
        await until("the bot is there") { feed.household.conversations.count == 1 }
        let talk = try #require(feed.household.conversations.first)
        talk.isOpen = true
        await until("its answer is there") { talk.messages.contains { $0.id == "m" } }
        return (feed, talk)
    }
    private func turn(_ id: String, _ talk: Conversation) -> InQueue? {
        guard case .mine(let mine)? = talk.messages.first(where: { $0.id == id })?.kind, case .queued(let turn) = mine.state else { return nil }
        return turn
    }

    @Test(.shows("chat.steer", "chat.interrupt", "chat.queue")) func aMessageGoesTheWayItWasSent() async throws {
        let way = Waiting(), (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        #expect(talk.ways == [.steer, .interrupt, .queue])
        talk.send("Shorter", way: .steer)
        talk.send("No, stop", way: .interrupt)
        talk.send("And then this", way: .queue)
        await until("all are there") { way.did.count == 3 }
        #expect(way.did == ["Shorter - -", "No, stop interrupt m", "And then this queue -"])
        await until("the last one waits") { talk.messages.last.map { turn($0.id, talk) != nil } == true }
        let last = try #require(talk.messages.last), it = try #require(turn(last.id, talk))
        #expect(it.words("Kiko") == "Waits until Kiko is done" && it.ways == [.steer, .interrupt] && it.canEdit && !it.isHeld)
    }

    @Test(.shows("chat.queue")) func nothingWaitsForABotThatRests() async throws {
        let way = Waiting(writes: false), (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        #expect(talk.ways.isEmpty)
        talk.send("One", way: .queue)
        await until("it is there") { way.did.count == 1 }
        talk.send("Two", way: .interrupt)
        await until("that one too") { way.did.count == 2 }
        #expect(way.did == ["One - -", "Two - -"])
    }

    @Test(.shows("chat.queue", "chat.interrupt")) func oneThatWaitsCanGoAnotherWayOrComeBack() async throws {
        func waits(_ id: String, _ more: [String: Any] = [:]) -> [String: Any] { ["id": id, "text": "Words of \(id)", "how": "queue", "created": 9].merging(more) { $1 } }
        let file: [String: Any] = ["id": "f", "name": "plan.pdf", "state": "read"]
        let way = Waiting(waiting: [waits("w1"), waits("w2"), waits("w3", ["files": [file]]), waits("w4", ["held": true]), waits("w5", ["how": "steer", "files": [file]]), waits("w6")])
        let (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        await until("they are there") { turn("w6", talk) != nil }
        #expect(turn("w3", talk)?.canEdit == false, "its file can't go back into the message box yet")
        #expect(turn("w4", talk)?.isHeld == true && turn("w4", talk)?.words("Kiko") == "Kiko didn’t get to this. It goes when you send it.")
        #expect(turn("w5", talk)?.steers == true && turn("w5", talk)?.ways == [.interrupt, .queue])
        // No answer comes twice, and it may be out already. Its words come back all the same.
        way.silent = 2
        #expect(await talk.turn("w1", .edit) == "Words of w1")
        #expect(way.did == Array(repeating: "DELETE w1 - -", count: 3) && turn("w1", talk) == nil)
        #expect(await talk.turn("w2", .go(.interrupt)) == nil)
        #expect(await talk.turn("w3", .remove) == nil)
        #expect(await talk.turn("w4", .send) == nil)
        #expect(way.did.suffix(3) == ["PATCH w2 interrupt m", "DELETE w3?files=drop - -", "PATCH w4 queue -"])
        way.refuses = true
        #expect(await talk.turn("w6", .edit) == nil, "it went in meanwhile, so its words aren't there twice")
        #expect(turn("w6", talk)?.problem == "It is in the chat already." && turn("w6", talk)?.doing == nil)
    }

    @Test(.shows("chat.queue")) func takingBackGoesOnUntilAnAnswerButNotForSomeoneWhoSignedOut() async throws {
        let way = Waiting(waiting: ["w1", "w2"].map { ["id": $0, "text": "Words of \($0)", "how": "queue", "created": 9] }), (feed, talk) = try await feed(way)
        await until("they are there") { turn("w2", talk) != nil }
        way.busy = 2
        #expect(await talk.turn("w1", .edit) == "Words of w1", "it was out already when Fenir was too busy to say so")
        #expect(way.did.count == 3)
        way.silent = .max
        let asked = Task { await talk.turn("w2", .edit) }
        await until("it is asked again") { way.did.count > 4 }
        #expect(feed.live.turning["w2"] == .edit, "another page of this chat doesn't offer it again")
        feed.live.end(forget: true)
        let count = way.did.count
        #expect(await asked.value == nil)
        #expect(way.did.count <= count + 1, "at most the one that was on its way")
    }

    @Test func anAnswerThatEndsIsSaidAlsoIfWhatWaitsChangesWithIt() {
        func all(_ state: Answer.State, _ turn: InQueue) -> [Message] {
            [Message(id: "m", at: .now, kind: .answer(Answer(text: "Done.", state: state))), Message(id: "w", at: .now, kind: .mine(Mine("And this", state: .queued(turn))))]
        }
        #expect(Conversation.changes(from: all(.writing, InQueue(ways: [.steer])), to: all(.done, InQueue(isHeld: true))) == [.replaced, .ended("m")])
        #expect(Conversation.changes(from: all(.done, InQueue(ways: [.steer])), to: all(.done, InQueue(isHeld: true))) == [.replaced])
    }

    @Test func oneWithoutAnythingLeftSaysSo() {
        #expect(InQueue(canEdit: false, isEmpty: true).words("Kiko") == "Its files didn’t arrive, so there is nothing to send.")
    }

    @Test func eachPersonHasTheirOwnUsualWay() throws {
        let name = UUID().uuidString, saved = try #require(UserDefaults(suiteName: name))
        defer { saved.removePersistentDomain(forName: name) }
        Sending.queue.keep(for: "ana", in: saved)
        #expect(Sending.usual(of: "ana", in: saved) == .queue && Sending.usual(of: "ben", in: saved) == .steer)
        Sending.interrupt.keep(for: "ben", in: saved)
        #expect(Sending.usual(of: "ana", in: saved) == .queue && Sending.usual(of: "ben", in: saved) == .interrupt)
    }
}
