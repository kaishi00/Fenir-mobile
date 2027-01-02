import Foundation
import Testing
@testable import Fenir

/// A Fenir in memory, whose connection can break at any point. It keeps what was sent, by its ID, as the real one does.
final class PretendFenir: Way, @unchecked Sendable {
    enum Fate { case answers, loses, never, no(Int, String) }
    private let lock = NSLock()
    private var _fate: @Sendable (_ method: String, _ path: String) -> Fate = { _, _ in .answers }
    private var _online = true
    private var _asked: [String] = []
    private var _messages: [[String: Any]] = []
    private var _files: [String: (size: Int, bytes: Data)] = [:]
    private var _words: String?, _writes = false, _look: [String: Any] = [:], _pictures: [String: Data] = [:]
    private var n = 10
    private var open: [UUID: AsyncThrowingStream<Piece, any Error>.Continuation] = [:]
    private var _listens: [String] = []

    var fate: @Sendable (String, String) -> Fate { get { lock.withLock { _fate } } set { lock.withLock { _fate = newValue } } }
    var asked: [String] { lock.withLock { _asked } }
    var listens: [String] { lock.withLock { _listens } }
    /// By ID, in the order in which they arrived.
    var arrived: [String] { lock.withLock { _messages.map { $0["id"] as! String } } }
    var texts: [String] { lock.withLock { _messages.map { $0["text"] as! String } } }
    /// What was said, as much of it as is here.
    var files: [String: Data] { lock.withLock { _files.mapValues(\.bytes) } }
    /// What it hears in a recording. Nil: nobody.
    var words: String? { get { lock.withLock { _words } } set { lock.withLock { _words = newValue } } }
    /// It is still writing out what was said.
    var writes: Bool { get { lock.withLock { _writes } } set { lock.withLock { _writes = newValue } } }
    /// What its bot has besides, and the bots' pictures by the path that the server knows them under. It knows no other spelling of one.
    var look: [String: Any] { get { lock.withLock { _look } } set { lock.withLock { _look = newValue } } }
    var pictures: [String: Data] { get { lock.withLock { _pictures } } set { lock.withLock { _pictures = newValue } } }
    var online: Bool {
        get { lock.withLock { _online } }
        set {
            let all = lock.withLock { _online = newValue; defer { if !newValue { open = [:] } }; return newValue ? [] : Array(open.values) }
            for one in all { one.finish(throwing: URLError(.networkConnectionLost)) }
        }
    }

    static var chat: [String: Any] { ["id": "c", "bot": "b", "kind": "bot-chat", "n": 2, "title": "", "model": NSNull(), "created": 1, "active": 1, "doing": "nothing", "ended": NSNull(), "read": 0, "answered": NSNull()] }
    static var bot: [String: Any] { ["id": "b", "n": 1, "name": "Kiko", "model": NSNull(), "chat": "c", "created": 1] }

    func listen(_ path: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            let id = UUID(), on = lock.withLock { _listens.append(path); if _online { open[id] = into }; return _online }
            guard on else { return into.finish(throwing: URLError(.notConnectedToInternet)) }
            into.yield(.began(status: 200, type: "text/event-stream; charset=utf-8"))
            if !path.contains("after=") { into.yield(.bytes(Data("id: p1\ndata: {\"kind\":\"start\"}\n\n".utf8))) }
        }
    }

    func say(_ update: [String: Any], place: String? = nil) {
        let data = String(decoding: try! JSONSerialization.data(withJSONObject: update), as: UTF8.self)
        for one in lock.withLock({ Array(open.values) }) { one.yield(.bytes(Data("\(place.map { "id: \($0)\n" } ?? "")data: \(data)\n\n".utf8))) }
    }

    func ask(_ method: String, _ path: String, headers _: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        let on = lock.withLock { _asked.append("\(method) \(path)"); return _online }
        guard on else { throw URLError(.notConnectedToInternet) }
        switch fate(method, path) {
        case .never: throw URLError(.cannotConnectToHost)
        case .no(let status, let why): return Heard(status: status, body: try JSONSerialization.data(withJSONObject: ["error": why]))
        case .loses:
            _ = answer(method, path, body)
            throw URLError(.networkConnectionLost)
        case .answers where path.contains("/picture/"): return pictures[path].map { Heard(status: 200, body: $0) } ?? Heard(status: 404, body: Data())
        case .answers: return Heard(status: 200, body: try JSONSerialization.data(withJSONObject: answer(method, path, body)))
        }
    }

    private func answer(_ method: String, _ path: String, _ body: Data?) -> [String: Any] {
        let said = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return lock.withLock {
            switch (method, path) {
            case ("GET", "/v1/bots"): return ["bots": [Self.bot.merging(_look) { $1 }]]
            case ("GET", "/v1/chats"): return ["chats": [Self.chat], "next": NSNull()]
            case ("GET", "/v1/chats/c/messages"): return ["messages": _messages, "next": NSNull()]
            case ("POST", "/v1/chats/c/messages"):
                if let have = _messages.first(where: { $0["id"] as? String == said["id"] as? String }) { return ["message": have] }
                n += 1
                let message: [String: Any] = ["id": said["id"]!, "chat": "c", "n": n, "created": n, "text": said["text"]!, "from": "person", "files": (said["files"] as? [String] ?? []).map { ["id": $0, "name": "Voice message.aac", "state": "arriving", "voice": true] }]
                _messages.append(message)
                return ["message": message]
            case ("PUT", "/v1/chats/c/read"): return ["chat": Self.chat]
            case ("GET", "/v1/hearing"): return ["on": true]
            case ("POST", "/v1/files"):
                let id = said["id"] as! String
                if _files[id] == nil { _files[id] = (said["size"] as! Int, Data()) }
                return file(id)
            case (_, _) where path.hasPrefix("/v1/files/"):
                let id = String(path.dropFirst(10).prefix(36))
                if method == "DELETE" { _files[id] = nil }
                if method == "PUT", let body, let from = path.split(separator: "=").last.flatMap({ Int($0) }), let has = _files[id]?.bytes.count, from <= has { _files[id]?.bytes.append(body.dropFirst(has - from)) }
                return file(id)
            case ("PUT", _) where path.hasPrefix("/v1/bots/b/picture?"):
                let asked = Dictionary(uniqueKeysWithValues: (URLComponents(string: path)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                guard let id = asked["id"], let still = asked["still"].flatMap({ Int($0) }), let body, still <= body.count else { return [:] }
                if _pictures["/v1/bots/b/picture/\(id)"] == nil {
                    n += 1
                    _pictures["/v1/bots/b/picture/\(id)"] = Data(body.prefix(still))
                    if still < body.count { _pictures["/v1/bots/b/picture/\(id)?moving=true"] = Data(body.dropFirst(still)) }
                    _look = ["n": n, "picture": ["id": id, "moves": still < body.count, "color": asked["color"] ?? ""] as [String: Any]]
                }
                return ["bot": Self.bot.merging(_look) { $1 }]
            case ("DELETE", _) where path.hasPrefix("/v1/bots/b/picture?"):
                n += 1
                _look = ["n": n, "face": ["shape": "wolf"]]
                return ["bot": Self.bot.merging(_look) { $1 }]
            default: return [:]
            }
        }
    }
}

private extension PretendFenir {
    /// Inside the lock.
    func file(_ id: String) -> [String: Any] {
        guard let file = _files[id] else { return [:] }
        let isWhole = file.bytes.count == file.size
        var all: [String: Any] = ["id": id, "size": file.size, "has": file.bytes.count, "state": isWhole ? "ready" : "arriving"]
        if isWhole { all["heard"] = ["state": _writes ? "waits" : _words == nil ? "none" : "done"] }
        if isWhole, !_writes, let _words { all["words"] = _words }
        return ["file": all]
    }
}

/// Waits for something that happens by itself.
@MainActor func until(_ what: Comment = "", _ isSo: () -> Bool) async {
    for _ in 0..<1000 {
        if isSo() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("It never came to this: \(what)")
}

@MainActor struct LiveTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let fenir = PretendFenir()
    private let ana = Wire.Me(person: "ana", name: "Ana", role: "owner", session: "s")

    private func open(_ me: Wire.Me? = nil, version: String = "1", quiet: Duration = .milliseconds(30)) -> Live {
        let fast = Live.Pace(connect: [.milliseconds(5)], send: [.milliseconds(5)], load: [.milliseconds(5)], quiet: quiet, save: .milliseconds(5), draw: .milliseconds(1))
        let me = me ?? ana
        return Live(me: me, asker: Asker(way: fenir, secret: "s", language: "en"), saves: Saves(person: me.person, in: folder, version: version), pace: fast)
    }

    @Test(.shows("chat.reconnect")) func goesOnWhereItStopped() async {
        let live = open()
        live.onScreen = ["c"]
        live.begin()
        await until("the lists are here") { live.known.listed && live.known.older["c"] != nil }
        fenir.say(["kind": "message", "message": ["id": "m", "chat": "c", "n": 5, "created": 5, "text": "Once", "from": "model", "model": ["account": "a", "model": "m"], "state": "writing"]], place: "p2")
        fenir.say(["kind": "text", "chat": "c", "message": "m", "at": 4, "text": " upon"])
        await until("the words") { live.known.state.messages["c"]?.last?.text == "Once upon" }

        fenir.online = false
        await until("it says so") { live.line.told }
        #expect(live.known.state.messages["c"]?.last?.text == "Once upon")
        fenir.online = true
        await until("it is back") { live.line.on }
        #expect(fenir.listens.last == "/v1/updates?after=p2")
        fenir.say(["kind": "text", "chat": "c", "message": "m", "at": 9, "text": " a time"])
        await until("the rest") { live.known.state.messages["c"]?.last?.text == "Once upon a time" }
        live.end(forget: true)
    }

    @Test func aShortDropIsNeverMentioned() async {
        let live = open(quiet: .milliseconds(600)) // long enough for a busy computer to be back in time
        var told = false
        live.changed = { if $0 == .line, live.line.told { told = true } }
        live.begin()
        await until { live.line.on }
        fenir.online = false
        fenir.online = true
        await until { live.line.on }
        try? await Task.sleep(for: .milliseconds(700))
        #expect(!told)
        live.end(forget: true)
    }

    @Test func whatIsSentIsThereAtOnceAndArrivesOnce() async {
        let live = open()
        live.begin()
        await until { live.known.listed }
        // It arrives, and its answer is lost on the way back.
        let lost = Counter()
        fenir.fate = { method, _ in method == "POST" && lost.next() <= 2 ? .loses : .answers }
        let id = live.send("Water the garden", to: "c")!
        #expect(live.known.unsent.map(\.id) == [id])
        live.send("And the roses", to: "c")
        await until("both are sent") { live.known.unsent.isEmpty }
        #expect(fenir.texts == ["Water the garden", "And the roses"])
        #expect(live.known.state.messages["c"]?.map(\.text) == fenir.texts)
        live.end(forget: true)
    }

    @Test func whatIsWrittenWithoutAConnectionWaitsAndSurvivesTheApp() async {
        var live = open()
        live.begin()
        await until { live.known.listed }
        fenir.online = false
        await until { live.line.told }
        let first = live.send("One", to: "c")!, second = live.send("Two", to: "c")!
        #expect(live.known.unsent.map(\.how) == [.waiting, .waiting])
        #expect(live.takeBack(first) == "One")
        live.saveAndWait()
        live.end(forget: false)

        live = open()
        #expect(live.known.unsent.map(\.id) == [second])
        #expect(live.known.state.bots["b"]?.name == "Kiko")
        #expect(fenir.arrived.isEmpty)
        fenir.online = true
        live.begin()
        await until("it goes by itself") { live.known.unsent.isEmpty }
        #expect(fenir.texts == ["Two"])
        live.end(forget: true)
    }

    @Test func oneThatWasRefusedWaitsForThePerson() async {
        let live = open()
        live.begin()
        await until { live.known.listed }
        let times = Counter()
        fenir.fate = { method, _ in method == "POST" && times.next() == 1 ? .no(409, "This chat is full.") : .answers }
        let id = live.send("One", to: "c")!
        await until { live.known.unsent.first?.how == .refused }
        #expect(live.known.unsent.first?.why == "This chat is full.")
        live.send("Two", to: "c")
        await until("it holds up no other") { fenir.texts == ["Two"] }
        live.tryAgain(id)
        await until { live.known.unsent.isEmpty }
        #expect(fenir.texts == ["Two", "One"])
        live.end(forget: true)
    }

    @Test func theSavedCopyShowsBeforeTheServerAnswers() async {
        var live = open()
        live.onScreen = ["c"]
        live.begin()
        await until { live.known.listed && live.known.older["c"] != nil }
        live.send("Hello", to: "c")
        await until { live.known.unsent.isEmpty }
        live.saveAndWait()
        live.end(forget: false)

        fenir.online = false
        live = open()
        #expect(live.known.state.messages["c"]?.map(\.text) == ["Hello"])
        #expect(live.known.listed)
        live.end(forget: false)

        // Another version of the app may not have known all of it, so it shows that and loads it again.
        live = open(version: "2")
        #expect(live.known.state.messages["c"]?.map(\.text) == ["Hello"])
        #expect(!live.known.listed && live.known.state.reload == ["c"])
        live.end(forget: true)
    }

    @Test func nothingOfOnePersonIsThereForAnother() async {
        let live = open()
        live.onScreen = ["c"]
        live.begin()
        await until { live.known.older["c"] != nil }
        fenir.fate = { method, _ in method == "POST" ? .never : .answers }
        live.send("Only Ana's", to: "c")
        live.saveAndWait()

        // Ben's is empty while Ana's is still on the phone, and when Ana has signed out nothing of theirs is left.
        let ben = open(Wire.Me(person: "ben", name: "Ben", role: "member", session: "t"))
        #expect(ben.known == Known())
        var heard = false
        live.changed = { _ in heard = true }
        live.end(forget: true)
        func left() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
        #expect(left().allSatisfy { $0.hasPrefix("gone-") }, "it is nobody's at once")
        fenir.fate = { _, _ in .answers }
        fenir.say(["kind": "bot", "bot": ["id": "b", "n": 9, "name": "Ana's bot", "model": NSNull(), "chat": "c"]])
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!heard && live.known == Known() && fenir.arrived.isEmpty)
        // Removing what was put away can take longer on a busy computer.
        await until("nothing of Ana's is left") { left().isEmpty }
        #expect(open().known == Known())
        ben.end(forget: true)
    }

    @Test func aSessionThatTheServerEndedSaysSo() async {
        let live = open()
        var out = false
        live.signedOut = { out = true }
        live.begin()
        await until { live.known.listed }
        fenir.fate = { _, _ in .no(401, "Not signed in.") }
        live.send("Hello", to: "c")
        await until { out }
        #expect(live.known.unsent.first?.how == .waiting)
        live.end(forget: true)
    }

    @Test(.shows("chat.read")) func readingIsToldUntilItIsKnown() async throws {
        let live = open()
        live.begin()
        await until { live.known.listed }
        let answer = Wire.Message(id: "m", chat: "c", n: 20, created: 20, text: "Hi", from: .model, state: .done)
        var chat = PretendFenir.chat
        (chat["n"], chat["answered"]) = (21, 20)
        fenir.say(["kind": "chat", "chat": chat], place: "p3")
        await until { live.known.state.chats["c"].map(live.isUnread) == true }
        let times = Counter()
        fenir.fate = { method, _ in method == "PUT" && times.next() == 1 ? .loses : .answers }
        live.read(answer)
        #expect(live.known.state.chats["c"].map(live.isUnread) == false)
        await until("it is told") { live.known.reads.isEmpty }
        #expect(live.known.state.chats["c"].map(live.isUnread) == false)
        #expect(fenir.asked.filter { $0.hasPrefix("PUT") }.count == 2)
        live.end(forget: true)
    }

    /// IDs have dashes, and the server knows them only as they are.
    /// A lost answer changes nothing: the same one goes out again, and is there once. What was just given doesn't come back over the line.
    @Test(.shows("bot.picture")) func aBotGetsAPicture() async throws {
        let live = open(), picture = OwnPicture(id: UUID().uuidString, still: Data("RIFF still".utf8), moving: Data("RIFF moving".utf8), color: "#a9b6ff")
        live.begin()
        await until("its bot is there") { live.known.state.bots["b"] != nil }
        fenir.fate = { method, _ in method == "PUT" ? .loses : .answers }
        await #expect(throws: (any Error).self) { try await live.give(picture, to: "b") }
        fenir.fate = { _, _ in .answers }
        try await live.give(picture, to: "b")
        #expect(live.known.state.bots["b"]?.picture == Wire.Picture(id: picture.id, moves: true, color: "#a9b6ff"))
        #expect(fenir.pictures.count == 2 && fenir.pictures["/v1/bots/b/picture/\(picture.id)?moving=true"] == picture.moving)
        #expect(await live.picture(picture.id, of: "b") == picture.still)
        #expect(await live.picture(picture.id, of: "b", moving: true) == picture.moving)
        #expect(!fenir.asked.contains { $0.hasPrefix("GET") && $0.contains("/picture/") })
        try await live.takePicture(from: "b", id: UUID().uuidString)
        #expect(live.known.state.bots["b"]?.picture == nil && live.known.state.bots["b"]?.face?.shape == "wolf")
        live.end(forget: true)
    }

    /// Whoever signs in next on this phone finds nothing of the pictures that somebody had here.
    @Test(.shows("bot.picture")) func aPictureNeverShowsForSomebodyElse() async throws {
        let live = open(), picture = OwnPicture(id: UUID().uuidString, still: Data("RIFF still".utf8), moving: Data("RIFF moving".utf8), color: "#a9b6ff")
        live.begin()
        await until("its bot is there") { live.known.state.bots["b"] != nil }
        try await live.give(picture, to: "b")
        #expect(await live.picture(picture.id, of: "b", moving: true) == picture.moving)
        // The server has none for anyone from here on, so what comes is what this phone kept.
        fenir.pictures = [:]
        func finds(_ live: Live) async -> Bool {
            let still = await live.picture(picture.id, of: "b"), moving = await live.picture(picture.id, of: "b", moving: true)
            return still != nil || moving != nil
        }
        #expect(await finds(live))
        let ben = open(Wire.Me(person: "ben", name: "Ben", role: "member", session: "s"))
        #expect(await !finds(ben))
        ben.end(forget: true)
        live.end(forget: true)
        #expect(await !finds(open()))
    }

    @Test func aBotsOwnPictureIsFetchedOnce() async {
        let live = open(), id = UUID().uuidString, picture = Data("RIFF".utf8)
        fenir.pictures = ["/v1/bots/b-1/picture/\(id)": picture]
        #expect(await live.picture(id, of: "b-1") == picture)
        #expect(await live.picture(id, of: "b-1") == picture)
        #expect(fenir.asked.filter { $0.contains("/picture/") }.count == 1)
        #expect(await live.picture("../me", of: "b-1") == nil)
        live.end(forget: true)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}
