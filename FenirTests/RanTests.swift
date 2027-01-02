import Foundation
import Testing
@testable import Fenir

/// A bot with one answer that ran commands. One of them goes on.
private final class Runs: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _did: [String] = [], _refuses = false, _isGone = false, _state = "running"
    var did: [String] { lock.withLock { _did } }
    var refuses: Bool { get { lock.withLock { _refuses } } set { lock.withLock { _refuses = newValue } } }
    var isGone: Bool { get { lock.withLock { _isGone } } set { lock.withLock { _isGone = newValue } } }
    /// How long an output stays on its way.
    private var _holds = false
    var holds: Bool { get { lock.withLock { _holds } } set { lock.withLock { _holds = newValue } } }
    private let stopping: Bool
    private var _into: AsyncThrowingStream<Piece, any Error>.Continuation?, _n = 5
    init(stopping: Bool = false) { self.stopping = stopping }

    func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            lock.withLock { _into = into }
            into.yield(.began(status: 200, type: "text/event-stream"))
            into.yield(.bytes(Data("id: p1\ndata: {\"kind\":\"start\"}\n\n".utf8)))
        }
    }

    private func message(_ stopping: Bool, n: Int) -> [String: Any] {
        var long: [String: Any] = ["kind": "command", "id": "long", "text": "make all\nmake test", "boxed": false, "sites": [], "state": "running", "code": NSNull(), "why": NSNull(), "output": NSNull()]
        if stopping { long["stopping"] = true; long["machine"] = "workshop" }
        return ["id": "m", "chat": "c", "n": n, "created": 2, "text": "It builds.", "from": "model", "state": "done", "model": ["account": "a", "model": "m"], "did": [long]]
    }
    /// Whether the command is stopping, as an update.
    func say(stopping: Bool) throws {
        let (n, into) = lock.withLock { _n += 1; return (_n, _into) }
        let data = try JSONSerialization.data(withJSONObject: ["kind": "message", "message": message(stopping, n: n)])
        into?.yield(.bytes(Data("id: p\(n)\ndata: ".utf8) + data + Data("\n\n".utf8)))
    }

    func ask(_ method: String, _ path: String, headers _: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        func answer(_ what: [String: Any], _ status: Int = 200) throws -> Heard { Heard(status: status, body: try JSONSerialization.data(withJSONObject: what)) }
        let chat: [String: Any] = ["id": "c", "bot": "b", "kind": "bot-chat", "n": 5, "title": "", "created": 1, "active": 9, "doing": "nothing"]
        if path.hasSuffix("/read") { return try answer(["error": "Not here."], 404) }
        if method != "GET" {
            lock.withLock { _did.append("\(method) \(path) \(body.map { String(decoding: $0, as: UTF8.self) } ?? "")") }
            if isGone { throw NoAnswer() }
            return refuses ? try answer(["error": "This command isn’t there."], 404) : try answer([:])
        }
        switch path {
        case "/v1/bots": return try answer(["bots": [["id": "b", "n": 1, "name": "Kiko", "chat": "c", "created": 1]]])
        case "/v1/chats": return try answer(["chats": [chat]])
        case "/v1/chats/c": return try answer(["chat": chat, "memories": 0, "files": 0, "ran": true])
        case "/v1/chats/c/messages": return try answer(["messages": [message(stopping, n: 5)]])
        default: return try answer(["error": "Not there."], 404)
        }
    }
    func load(_ path: String, headers _: [String: String], to: URL) async throws -> Int {
        lock.withLock { _did.append("LOAD \(path)") }
        guard path == "/v1/chats/c/commands/long/output" else { return 404 }
        while holds { try? await Task.sleep(for: .milliseconds(5)) }
        try Data("all of it".utf8).write(to: to)
        return 200
    }
}

@MainActor struct RanTests {
    private func command(_ id: String, _ more: [String: Any] = [:]) throws -> Wire.Did.Command {
        let whole: [String: Any] = ["kind": "command", "id": id, "text": "ls", "boxed": true, "sites": [String](), "state": "ended", "code": 0, "why": NSNull(), "output": NSNull()].merging(more) { $1 }
        return try JSONDecoder().decode(Wire.Did.Command.self, from: JSONSerialization.data(withJSONObject: whole))
    }
    private func ran(_ more: [String: Any] = [:]) throws -> Ran { Ran(try command("x", more)) }
    private func answer(_ commands: [Ran], _ state: Answer.State = .done, steps: Int = 1) -> Answer {
        var answer = Answer(text: "Done.", state: state)
        answer.commands = commands
        answer.steps = Array(repeating: Step(tool: "run", of: nil), count: steps)
        return answer
    }

    @Test(.shows("commands.run")) func howItWentIsSaid() throws {
        #expect(try ran().words == "Ran" && ran(["code": 127]).words == "Ended with error 127" && ran(["state": "running"]).words == "Running")
        #expect(try ran(["state": "unknown"]).words == "Nobody knows how it ended" && ran(["state": "refused"]).words == "Didn’t run")
        #expect(try ran(["machine": "workshop", "state": "stopped"]).words == "Stopped on workshop")
        // Without its number nobody can say that it went well, and a state of a newer Fenir isn't taken for another one.
        #expect(try ran(["code": NSNull()]).state == .unknown && ran(["state": "paused"]).state == .other && !ran(["state": "paused"]).canStop)
        #expect(try ran(["text": NSNull()]).short == "This command was forgotten." && ran(["text": "\n cd a\nmake"]).short == "cd a")
        // An older server says less.
        #expect(try JSONDecoder().decode(Wire.Did.Command.self, from: Data(#"{"kind":"command","id":"a","state":"running"}"#.utf8)).text == nil)
    }

    @Test(.shows("commands.run")) func whatItCouldDoIsSaid() throws {
        #expect(try ran().could?.hasSuffix("reach no site.") == true)
        #expect(try ran(["web": true, "sites": ["a.example"]]).could?.hasSuffix("reach any public site and a.example.") == true)
        #expect(try ran(["boxed": false]).could == "With all that your own account on that computer can do.")
        #expect(try ran(["machine": "workshop", "boxed": true]).could == "On workshop, with all that the account there can do.")
        #expect(try ran(["state": "refused"]).could == nil)
    }

    @Test(.shows("work.output")) func whatIsMissingOfAnOutputIsSaidWhereItIsMissing() throws {
        let part: [String: Any] = ["head": "begün", "tail": "end", "bytes": 5009]
        #expect(try ran(["output": ["head": "begün", "tail": "end", "bytes": 9]]).printed == "begünend", "bytes are counted, not letters")
        #expect(try ran(["output": part, "state": "running"]).printed?.contains("still on its way") == true)
        #expect(try ran(["output": part]).printed?.contains("which isn’t here") == true, "an older server doesn't say")
        #expect(try ran(["output": part, "rest": "lost"]).printed?.contains("wasn’t kept") == true)
        let saved = try #require(try ran(["output": part, "rest": "saved"]).printed)
        #expect(try ran(["output": part, "rest": "saved"]).copied == "begün\nend", "what the app says isn't copied with it")
        #expect(try ran(["output": ["head": "begün\n", "tail": "end", "bytes": 5009]]).copied == "begün\nend")
        #expect(saved.hasPrefix("begün\n… ") && saved.hasSuffix(" …\nend") && saved.contains("in the whole output"))
        #expect(try ran().silence == "It printed nothing." && ran(["rest": "lost"]).silence == "What it printed isn’t kept anymore.")
        #expect(try ran(["state": "running"]).silence == nil && ran(["state": "unknown"]).silence == nil)
    }

    @Test(.shows("commands.see")) func whatGoesOnStandsUnderTheAnswerAndTheRestIsBehindItsLine() throws {
        let ended = Ran(try command("a")), failed = Ran(try command("b", ["code": 1])), runs = Ran(try command("c", ["state": "running"])), lost = Ran(try command("d", ["state": "unknown"]))
        #expect(RanBelow(answer([ended, failed])) == nil && answer([ended, failed]).leadsToCommands)
        #expect(RanBelow(answer([ended, runs, lost]))?.shown.map(\.id) == ["c", "d"])
        // While the bot works the last one stays, until the next one runs.
        #expect(RanBelow(answer([ended, failed], .thinking))?.shown.map(\.id) == ["b"])
        #expect(RanBelow(answer([ended, runs], .writing))?.shown.map(\.id) == ["c"])
        // One that didn't simply end stays either way.
        #expect(RanBelow(answer([lost, runs], .writing))?.shown.map(\.id) == ["d", "c"] && RanBelow(answer([lost, ended], .thinking))?.shown.map(\.id) == ["d", "a"])
        // Without that line, all of them are under it. What goes on is never folded away.
        let many = try [Ran(command("0", ["state": "running"]))] + (1...6).map { Ran(try command("\($0)")) }
        let below = try #require(RanBelow(answer(many, steps: 0)))
        #expect(below.shown.map(\.id) == ["0", "4", "5", "6"] && below.more == 3)
        #expect(RanBelow(answer(Array(many.reversed()), steps: 0))?.shown.map(\.id) == ["3", "2", "1", "0"])
    }

    @Test(.shows("commands.see")) func oneThatEndsAfterItsAnswerChangesOnlyItsOwnRow() throws {
        func message(_ commands: [Ran], _ state: Answer.State = .done) -> Message { Message(id: "m", at: .now, kind: .answer(answer(commands, state))) }
        let runs = Ran(try command("a", ["state": "running"])), ended = Ran(try command("a"))
        #expect(Conversation.changes(from: [message([runs])], to: [message([ended])]) == [.commands("m")])
        #expect(Conversation.changes(from: [message([runs], .writing)], to: [message([ended])]) == [.commands("m"), .finished("m")])
        #expect(Conversation.changes(from: [message([])], to: [message([ended])]) == [.replaced], "its line leads somewhere now")
    }

    private func feed(_ way: Runs, person: String = "ana", in folder: URL = .temporaryDirectory.appending(path: UUID().uuidString)) async throws -> (Feed, Conversation) {
        let live = Live(me: Wire.Me(person: person, name: person, role: "owner", session: "s"), asker: Asker(way: way, secret: "x"), saves: Saves(person: person, in: folder))
        let feed = Feed(live: live, address: URL(string: "http://fenir.local")!)
        live.begin()
        await until("the bot is there") { feed.household.conversations.contains { $0.id == "c" } }
        let talk = try #require(feed.household.conversations.first { $0.id == "c" })
        talk.isOpen = true
        await until("its command is there") { talk.commands["m"]?.count == 1 }
        return (feed, talk)
    }

    @Test(.shows("commands.see")) func oneThatRunsIsStoppedOnce() async throws {
        let way = Runs(), (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        talk.stop(command: "long", of: "m")
        #expect(talk.commands["m"]?.first?.isAsked == true, "it shows at once")
        talk.stop(command: "long", of: "m")
        talk.stop(command: "another", of: "m")
        await until("it was asked") { !way.did.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(way.did == ["POST /v1/chats/c/commands/long/stop {}"] && talk.commands["m"]?.first?.isAsked == true)
    }

    @Test(.shows("commands.see")) func aStopThatDidNotWorkIsSaidAndCanBeTriedAgain() async throws {
        let way = Runs(), (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        way.refuses = true
        talk.stop(command: "long", of: "m")
        await until("it says why") { talk.commands["m"]?.first?.problem == "This command isn’t there." }
        #expect(talk.commands["m"]?.first?.isAsked == false)
        (way.refuses, way.isGone) = (false, true)
        talk.stop(command: "long", of: "m")
        await until("it says that it may go on") { talk.commands["m"]?.first?.problem?.contains("may go on") == true }
        #expect(way.did.count == 2)
    }

    @Test(.shows("commands.see")) func aStopThatCameToNothingCanBeAskedForAgain() async throws {
        let way = Runs(), (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        func it() -> Ran? { talk.commands["m"]?.first }
        talk.stop(command: "long", of: "m")
        await until("it was asked") { way.did.count == 1 }
        try way.say(stopping: true)
        await until("it is stopping") { it()?.isStopping == true && it()?.isAsked == false }
        try way.say(stopping: false)
        await until("it goes on") { it()?.isStopping == false }
        #expect(it()?.isAsked == false)
        talk.stop(command: "long", of: "m")
        await until("it was asked again") { way.did.count == 2 }
    }

    @Test(.shows("commands.see")) func nobodyHasToWaitForAComputerThatIsAway() async throws {
        let way = Runs(stopping: true), (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        #expect(talk.commands["m"]?.first?.isStopping == true && talk.commands["m"]?.first?.isAsked == false)
        talk.stop(command: "long", of: "m")
        await until("it was asked") { way.did == [#"POST /v1/chats/c/commands/long/stop {"wait":false}"#] }
    }

    @Test(.shows("work.output", "work.clear")) func allThatItPrintedComesAndItsFilesGo() async throws {
        let way = Runs(), (feed, talk) = try await feed(way)
        defer { feed.live.end(forget: true) }
        #expect(try String(contentsOf: try await talk.output(of: "long"), encoding: .utf8) == "all of it")
        await #expect(throws: NoAnswer.self) { try await talk.output(of: "../other") }
        #expect(try await talk.hasRun())
        try await talk.clearFiles()
        #expect(way.did == ["LOAD /v1/chats/c/commands/long/output", "DELETE /v1/chats/c/commands/files "])
        way.isGone = true
        await #expect(throws: NoAnswer.self) { try await talk.clearFiles() }
    }

    /// Ana asks for an output and signs out while it is on its way. Ben signs in, and it comes: nobody gets it.
    @Test(.shows("work.output")) func anOutputThatComesAfterSigningOutIsNobodys() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), way = Runs(), (feed, talk) = try await self.feed(way, in: folder)
        way.holds = true
        let model = AppModel(household: feed.household), stage = Shown()
        model.stage = stage
        model.went(to: "c")
        let whole = Task { try await talk.output(of: "long") }, look = Task { await model.look(atOutputOf: "long", of: talk) }
        await until("both are on their way") { way.did.count { $0.hasPrefix("LOAD") } == 2 }
        feed.live.end(forget: true)
        let (next, _) = try await self.feed(Runs(), person: "ben", in: folder)
        defer { next.live.end(forget: true) }
        way.holds = false
        await #expect(throws: CancellationError.self) { try await whole.value }
        await look.value
        #expect(stage.did.isEmpty, "nothing opens and nothing is said")
        let left = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.lastPathComponent == "output.txt" }
        #expect(left.isEmpty)
    }
}

/// Notes what would be shown over the page.
@MainActor private final class Shown: Stage {
    var did: [String] = []
    func look(at file: URL, _: Attached) { did.append(file.path) }
    func tell(_ text: String, settings _: Bool) { did.append(text) }
    func open(_: String?) {}
    func show(_: String) {}
    func openSettings() {}
    func openSettings(at _: SettingsPlace) {}
    func openPlan(at _: PlanPlace) {}
    func closeSettings() {}
    func dockChanged() {}
    func buzz(strong _: Bool) {}
    func conversationsChanged() {}
    func pick(_: PickFrom, for _: String) {}
    func pickPicture(_: PickFrom, _: @escaping (@escaping () async -> Picked?) -> Void) {}
}
