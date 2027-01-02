import Foundation
import Testing
@testable import Fenir

struct AddressTests {
    private func places(_ typed: String) throws -> [String] { try Address(typed).places.map(\.absoluteString) }

    @Test func whatPeopleTypeIsAnAddress() throws {
        #expect(try places("fenir.example.ts.net") == ["https://fenir.example.ts.net"])
        #expect(try places(" https://fenir.example.com/home?x=1 ") == ["https://fenir.example.com"])
        // At home there is rarely a certificate.
        #expect(try places("192.168.1.20") == ["https://192.168.1.20", "http://192.168.1.20:8420"])
        #expect(try places("fenir.local:9000") == ["https://fenir.local:9000", "http://fenir.local:9000"])
        #expect(try places("http://tower:8420") == ["http://tower:8420"])
        for wrong in ["", "what is it", "ftp://fenir.local", "https://ana:secret@fenir.local", "https://"] { #expect(throws: Address.Trouble.unreadable) { try Address(wrong) } }
    }

    @Test func tailscaleIsNamedWhereItIsNeeded() throws {
        for its in ["tower.tail1234.ts.net", "https://tower.tail1234.ts.net", "100.101.102.103"] { #expect(try Address(its).needsTailscale, "\(its)") }
        for other in ["192.168.1.20", "fenir.local", "100.20.1.1", "ts.net.example.com", "100.101.102.103.example.com"] { #expect(try !Address(other).needsTailscale, "\(other)") }
    }

    @Test func noPasswordGoesOverTheInternetUnencrypted() throws {
        #expect(throws: Address.Trouble.unencrypted) { try Address("http://fenir.example.com") }
        #expect(throws: Address.Trouble.unencrypted) { try Address("http://8.8.8.8:8420") }
        for far in ["fenir.example.com", "8.8.8.8", "172.32.0.1", "192.169.1.1", "100.128.0.1", "1000.1.1.1", "3232235777", "0x7f000001", "2001:db8::1", "fenir.local.example.com"] {
            #expect(!Address.isNear(far), "\(far)")
        }
        for near in ["10.0.0.4", "172.16.3.1", "192.168.0.2", "100.101.102.103", "169.254.1.1", "127.0.0.1", "localhost", "tower", "Fenir.local", "[fd12:3456::1]", "fe80::1"] { #expect(Address.isNear(near), "\(near)") }
    }

    @Test func anInvitationHoldsItsCode() throws {
        let link = try Address("https://fenir.example.com/join#abc-123")
        #expect(link.code == "abc-123" && link.places.map(\.absoluteString) == ["https://fenir.example.com"])
        #expect(try Address("https://fenir.example.com/#abc").code == nil && Address("https://fenir.example.com/join#").code == nil)
    }
}

/// A Fenir with two people, each with a bot of their own. What it gives goes by the secret alone.
final class TwoPeople: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _ended: Set<String> = [], _asked: [String] = [], _offline = false, _slow = false, _got: [String] = []
    /// Who wrote what.
    var got: [String] { lock.withLock { _got } }
    private var open: [(secret: String, into: AsyncThrowingStream<Piece, any Error>.Continuation)] = []
    var asked: [String] { lock.withLock { _asked } }
    var offline: Bool { get { lock.withLock { _offline } } set { lock.withLock { _offline = newValue } } }
    /// Nobody has set it up.
    var isNew: Bool { get { lock.withLock { _isNew } } set { lock.withLock { _isNew = newValue } } }
    /// It is set up, and the answer never arrives.
    var losesAnswer: Bool { get { lock.withLock { _losesAnswer } } set { lock.withLock { _losesAnswer = newValue } } }
    private var _isNew = false, _losesAnswer = false
    /// Answers about chats come late.
    var slow: Bool { get { lock.withLock { _slow } } set { lock.withLock { _slow = newValue } } }

    private func who(_ headers: [String: String]) -> String? {
        let secret = headers["authorization"].map { String($0.dropFirst("Bearer ".count)) }
        return lock.withLock { secret.flatMap { _ended.contains($0) ? nil : $0 } }
    }

    /// Signed out on another device.
    func end(_ secret: String) {
        let all = lock.withLock { _ended.insert(secret); return open }
        for one in all where one.secret == secret { one.into.finish() }
    }

    func listen(_: String, headers: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            guard let who = who(headers) else {
                into.yield(.began(status: 401, type: "application/json"))
                into.yield(.bytes(Data(#"{"error":"Sign in first."}"#.utf8)))
                return into.finish()
            }
            lock.withLock { open.append((who, into)) }
            into.yield(.began(status: 200, type: "text/event-stream"))
            into.yield(.bytes(Data("id: p1\ndata: {\"kind\":\"start\"}\n\n".utf8)))
        }
    }

    func ask(_ method: String, _ path: String, headers: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        if offline { throw URLError(.cannotConnectToHost) }
        lock.withLock { _asked.append("\(method) \(path)") }
        let said = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func answer(_ what: [String: Any], _ status: Int = 200) throws -> Heard { Heard(status: status, body: try JSONSerialization.data(withJSONObject: what)) }
        switch (method, path) {
        case ("GET", "/v1/house"): return try answer(["setUp": !isNew])
        case ("POST", "/v1/set-up"):
            guard isNew, said["code"] as? String == "K7Q2" else { return try answer(["error": "That isn’t the code."], 403) }
            isNew = false
            if losesAnswer { throw URLError(.networkConnectionLost) }
            let who = (said["name"] as? String ?? "").lowercased()
            return try answer(["person": who, "session": "s", "secret": who])
        case ("POST", "/v1/sign-in"):
            guard let name = said["name"] as? String, said["password"] as? String == "right for \(name)" else { return try answer(["error": "That name and password don’t go together."], 403) }
            #expect(said["keep"] as? String == "secret")
            _ = lock.withLock { _ended.remove(name.lowercased()) }
            return try answer(["person": name.lowercased(), "session": "s", "secret": name.lowercased()])
        case ("POST", "/v1/join/look"):
            return said["code"] as? String == "good" ? try answer(["kind": "invite", "name": "Ben", "by": "Ana"]) : try answer(["error": "No."], 403)
        case ("POST", "/v1/join"): return try answer(["person": "ben", "session": "s", "secret": "ben"])
        default: break
        }
        guard let who = who(headers) else { return try answer(["error": "Sign in first."], 401) }
        if slow, path.contains("chats") { try? await Task.sleep(for: .milliseconds(60)) }
        switch (method, path) {
        case ("GET", "/v1/me"): return try answer(["person": who, "name": who.capitalized, "role": "owner", "session": "s"])
        case ("DELETE", "/v1/sign-in"):
            _ = lock.withLock { _ended.insert(who) }
            return try answer([:])
        case ("GET", "/v1/bots"): return try answer(["bots": [["id": "b-\(who)", "n": 1, "name": "Bot of \(who)", "chat": "c-\(who)", "created": 1, "instructions": "Helps \(who)."]]])
        case ("GET", "/v1/chats"): return try answer(["chats": [["id": "c-\(who)", "bot": "b-\(who)", "kind": "bot-chat", "n": 2, "title": "", "created": 1, "active": 1, "doing": "nothing"],
                                                                      ["id": "t-\(who)", "bot": "b-\(who)", "kind": "task", "n": 2, "title": "Task of \(who)", "created": 1, "active": 1, "doing": "thinking", "task": ["from": "c-\(who)", "goal": "Goal of \(who)", "state": "running", "used": 5]]]])
        case ("GET", "/v1/chats/c-\(who)/messages"): return try answer(["messages": [["id": "m-\(who)", "chat": "c-\(who)", "n": 2, "created": 2, "text": "Secret of \(who)", "from": "person"]]])
        case ("POST", "/v1/chats/c-\(who)/messages"):
            let id = said["id"] as? String ?? "", text = said["text"] as? String ?? ""
            lock.withLock { _got.append("\(who): \(text)") }
            return try answer(["message": ["id": id, "chat": "c-\(who)", "n": 3, "created": 3, "text": text, "from": "person"]])
        default: return try answer(["error": "Not there."], 404)
        }
    }
}

@MainActor struct GettingInTests {
    /// Stands in for the keychain, which survives the app.
    private final class Ring { var binding: PhoneBinding?; var breaks = false }
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let fenir = TwoPeople(), ring = Ring()

    private func session() -> Session {
        let fenir = fenir, ring = ring
        return Session(folder: folder, way: { _ in fenir }, binding: { ring.binding }, bind: {
            if ring.breaks { throw CocoaError(.fileWriteUnknown) }
            ring.binding = PhoneBinding(server: $0, secret: $1)
        }, unbind: { ring.binding = nil })
    }

    private func gate(_ session: Session) -> Gate {
        let fenir = fenir
        return Gate(device: "Test", way: { _ in fenir }) { try await session.signedIn($0, server: $1, secret: $2, isWanted: $3) }
    }

    private func signIn(_ name: String, to session: Session) async {
        let gate = gate(session)
        gate.place = "fenir.local"
        gate.find()
        await until("the address is found") { gate.step == .signIn }
        (gate.name, gate.password) = (name, "right for \(name)")
        gate.signIn()
        await until("\(name) is in") { session.feed != nil }
        #expect(gate.password.isEmpty || session.feed != nil)
    }

    /// Everything on the phone, as one text.
    private var saved: String {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
    }

    @Test(.shows("account.sign-in")) func onlyTheRightPasswordLetsIn() async {
        let session = session(), gate = gate(session)
        gate.place = "fenir.local"
        gate.find()
        await until("the address is found") { gate.step == .signIn }
        (gate.name, gate.password) = ("Ana", "wrong")
        gate.signIn()
        await until("the server says no") { gate.problem != nil }
        #expect(gate.problem == "That name and password don’t go together." && session.feed == nil && ring.binding == nil)
        gate.password = "right for Ana"
        gate.signIn()
        await until("Ana is in") { session.feed != nil }
        #expect(ring.binding?.secret == "ana" && session.feed?.household.person.name == "Ana")
        await until("with her bot") { session.feed?.household.conversations.first?.messages.count == 1 }
        #expect(session.feed?.household.conversations.first?.bot.role == "Helps ana")
    }

    /// Holds what Ana is told of how Fenir is reached until it is let go.
    private final class Holding: Way, @unchecked Sendable {
        private let lock = NSLock(), home: TwoPeople
        private var _holds = true, _said: [String] = []
        init(_ home: TwoPeople) { self.home = home }
        var said: [String] { lock.withLock { _said } }
        func letGo() { lock.withLock { _holds = false } }
        func ask(_ method: String, _ path: String, headers: [String: String], body: Data?, within seconds: TimeInterval) async throws -> Heard {
            guard path == "/v1/away" else { return try await home.ask(method, path, headers: headers, body: body, within: seconds) }
            let who = String((headers["authorization"] ?? "").dropFirst("Bearer ".count))
            while who == "ana", lock.withLock({ _holds }) { try await Task.sleep(for: .milliseconds(2)) }
            lock.withLock { _said.append(who) }
            return Heard(status: 200, body: Data(#"{"address":"https://\#(who).example.com"}"#.utf8))
        }
        func listen(_ path: String, headers: [String: String]) -> AsyncThrowingStream<Piece, any Error> { home.listen(path, headers: headers) }
    }

    /// What Ana was told, and came late, doesn't say where Ben's requests go.
    @Test func whatOnePersonWasToldDoesntCountForTheNext() async throws {
        let holding = Holding(fenir), ring = ring, server = try #require(AppLink(key: String(repeating: "ab", count: 32), at: ["192.168.1.20:8420"]).place)
        let session = Session(folder: folder, way: { _ in holding }, binding: { ring.binding }, bind: { ring.binding = PhoneBinding(server: $0, secret: $1) }, unbind: { ring.binding = nil })
        var learned: [String] = []
        session.learned = { said, _ in learned.append(said.address ?? "") }
        func me(_ name: String) throws -> Wire.Me { try JSONDecoder().decode(Wire.Me.self, from: Data(#"{"person":"\#(name)","name":"\#(name)","role":"owner","session":"s"}"#.utf8)) }
        try await session.signedIn(me("ana"), server: server, secret: "ana") { true }
        session.signOut(server: server)
        try await session.signedIn(me("ben"), server: server, secret: "ben") { true }
        await until("Ben is told") { learned == ["https://ben.example.com"] }
        holding.letGo()
        await until("Ana's answer came") { holding.said.contains("ana") }
        try await Task.sleep(for: .milliseconds(20))
        #expect(learned == ["https://ben.example.com"])
    }

    @Test func anInvitationLeadsIn() async {
        let session = session(), gate = gate(session)
        gate.place = "https://fenir.local/join#good"
        gate.find()
        await until("the invitation is read") { gate.step == .join(name: "Ben", by: "Ana") }
        #expect(!gate.place.contains("good"), "the code isn’t left to see")
        gate.newPassword = "short"
        gate.join()
        #expect(gate.problem != nil && !fenir.asked.contains("POST /v1/join"))
        gate.newPassword = "long enough to be one"
        gate.join()
        await until("Ben is in") { session.feed?.household.person.name == "Ben" }
    }

    private func atNewFenir() async -> (Session, Gate) {
        fenir.isNew = true
        let session = session(), gate = gate(session)
        gate.place = "fenir.local"
        gate.find()
        await until("nobody has set it up") { gate.step == .new && gate.busy == nil }
        return (session, gate)
    }

    @Test(.shows("account.sign-in")) func aNewFenirIsSetUpWithItsCode() async {
        let (session, gate) = await atNewFenir()
        gate.useSetUpCode()
        #expect(gate.step == .new && gate.problem != nil)
        gate.code = "guess"
        gate.useSetUpCode()
        (gate.name, gate.newPassword) = ("Ana", "short")
        gate.setUp()
        #expect(gate.step == .yourself && gate.problem != nil && !fenir.asked.contains("POST /v1/set-up"))
        gate.newPassword = "long enough to be one"
        gate.setUp()
        await until("the code is refused") { gate.step == .new && gate.busy == nil }
        #expect(gate.problem == "That isn’t the code." && session.feed == nil && ring.binding == nil)
        gate.code = " K7Q2 "
        gate.useSetUpCode()
        #expect(gate.name == "Ana" && gate.newPassword == "long enough to be one")
        gate.setUp()
        await until("Ana is in") { session.feed != nil }
        #expect(session.feed?.household.person.name == "Ana" && ring.binding?.secret == "ana")
    }

    @Test func aSetUpWhoseAnswerIsLostGoesOnWithSigningIn() async {
        let (session, gate) = await atNewFenir()
        fenir.losesAnswer = true
        (gate.code, gate.name, gate.newPassword) = ("K7Q2", "Ana", "right for Ana")
        gate.useSetUpCode()
        gate.setUp()
        await until("it says so") { gate.step == .signIn && gate.busy == nil }
        #expect(gate.problem != nil && session.feed == nil)
        gate.signIn()
        await until("Ana is in") { session.feed != nil }
    }

    @Test func aUsedLinkLeadsNowhere() async {
        let session = session(), gate = gate(session)
        gate.place = "https://fenir.local/join#used"
        gate.find()
        await until("it says so") { gate.problem != nil }
        #expect(session.feed == nil)
    }

    /// One person after the other on the same phone. Each step tries to find something of the one before.
    @Test(.shows("household.isolation")) func nothingOfThePersonBeforeIsLeft() async {
        let session = session()
        await signIn("Ana", to: session)
        await until("Ana’s chat") { session.feed?.household.conversations.first?.messages.isEmpty == false }
        let old = session.feed!
        old.live.send("Ana’s own words", to: "c-ana")
        old.live.saveAndWait()
        #expect(saved.contains("Secret of ana") && saved.contains("Ana’s own words"))

        // What Ana asked for is still on its way when she leaves.
        fenir.slow = true
        old.live.loadMessages("c-ana")
        session.signOut(server: URL(string: "http://fenir.local")!)
        #expect(session.feed == nil && ring.binding == nil)
        await until("nothing is on the phone") { !saved.lowercased().contains("ana") }
        await signIn("Ben", to: session)
        await until("Ben’s chat") { session.feed?.household.conversations.first?.messages.isEmpty == false }
        try? await Task.sleep(for: .milliseconds(120))
        session.feed?.live.saveAndWait()
        #expect(session.feed?.household.conversations.map(\.bot.name) == ["Bot of ben"])
        #expect(session.feed?.household.besides.map(\.title) == ["Task of ben"] && session.feed?.household.goingOn.map(\.name) == ["Task of ben"])
        await until("only Ben’s is there") { !saved.contains("Secret of ana") && !saved.contains("Ana’s own words") && saved.contains("Secret of ben") }
        #expect(old.live.known == Known(), "and what still runs of hers has nothing")
        await until("the server was told") { fenir.asked.contains("DELETE /v1/sign-in") }
    }

    /// The app ended between the two places where a sign-in is kept, or a backup brought one of them alone.
    @Test func halfASignInIsNone() async throws {
        let first = session()
        await signIn("Ana", to: first)
        first.feed?.live.saveAndWait()
        first.feed?.live.end(forget: false)
        ring.binding = PhoneBinding(server: URL(string: "http://fenir.local")!, secret: "ben")
        let second = session()
        second.open()
        #expect(second.feed == nil && ring.binding == nil)
        await until("nothing is left of hers") { !saved.lowercased().contains("ana") }
    }

    @Test(.shows("app.saved-copy")) func theSavedCopyIsThereAtOnce() async {
        let first = session()
        await signIn("Ana", to: first)
        await until("Ana’s chat") { first.feed?.household.conversations.first?.messages.isEmpty == false }
        first.feed?.live.saveAndWait()
        first.feed?.live.end(forget: false)
        fenir.offline = true
        let second = session()
        second.open()
        #expect(second.feed?.household.conversations.map(\.bot.name) == ["Bot of ana"] && second.feed?.household.isLoading == false)
        #expect(second.feed?.household.conversations.first?.messages.count == 1)
    }

    @Test func aPasswordIsOnlyForTheFenirItWasTypedFor() async {
        let gate = gate(session())
        gate.place = "fenir.local"
        gate.find()
        await until("the address is found") { gate.step == .signIn }
        gate.password = "right for Ana"
        gate.back()
        gate.find()
        await until("it is the same one") { gate.step == .signIn && gate.busy == nil }
        #expect(gate.password == "right for Ana")
        gate.back()
        gate.place = "tower.local"
        gate.find()
        await until("it is another one") { gate.step == .signIn && gate.busy == nil }
        #expect(gate.password.isEmpty)
    }

    @Test func aPageThatIsGoneSignsNobodyIn() async {
        let session = session(), gate = gate(session)
        gate.place = "fenir.local"
        gate.find()
        await until("the address is found") { gate.step == .signIn && gate.busy == nil }
        (gate.name, gate.password) = ("Ana", "right for Ana")
        gate.signIn()
        gate.end()
        await until("the session is ended") { fenir.asked.contains("DELETE /v1/sign-in") }
        #expect(session.feed == nil)
    }

    /// The page went while the phone was made ready for them.
    @Test(.shows("household.isolation")) func aPageThatGoesInTheMiddleSignsNobodyIn() async throws {
        let session = session(), fenir = fenir
        var asked: [Bool] = [], goes: () -> Void = {}
        let gate = Gate(device: "Test", way: { _ in fenir }) { me, server, secret, isWanted in
            asked.append(isWanted())
            goes()
            asked.append(isWanted())
            try await session.signedIn(me, server: server, secret: secret, isWanted: isWanted)
        }
        goes = { gate.end() }
        gate.place = "fenir.local"
        gate.find()
        await until("the address is found") { gate.step == .signIn && gate.busy == nil }
        (gate.name, gate.password) = ("Ana", "right for Ana")
        gate.signIn()
        await until("the session is ended") { fenir.asked.contains("DELETE /v1/sign-in") }
        #expect(asked == [true, false] && session.feed == nil && ring.binding == nil && !saved.lowercased().contains("ana"))
        await signIn("Ben", to: session)
        #expect(session.feed?.household.person.name == "Ben" && ring.binding?.secret == "ben")
    }

    @Test func aNameIsOneWordOfTheCommand() {
        #expect(Gate.forShell(" Ana ") == "Ana" && Gate.forShell("") == "name" && Gate.forShell("Ana Maria") == "\"Ana Maria\"" && Gate.forShell("a\"$b") == "\"a\\\"\\$b\"")
    }

    @Test(.shows("account.end-session")) func signedOutElsewhereIsOutHere() async {
        let session = session()
        await signIn("Ana", to: session)
        await until("Ana’s chat") { session.feed?.household.conversations.first?.messages.isEmpty == false }
        fenir.end("ana")
        await until("she is out") { session.feed == nil }
        #expect(session.told != nil && ring.binding == nil)
        await until("nothing is left of hers") { !saved.lowercased().contains("ana") }
    }

    /// Ana writes something without a connection, and is signed out on another device before it can go.
    private func anaIsOutBeforeItWent() async {
        let session = session()
        await signIn("Ana", to: session)
        await until("Ana’s chat") { session.feed?.household.conversations.first?.messages.isEmpty == false }
        fenir.offline = true
        session.feed?.live.send("Only on this phone", to: "c-ana")
        fenir.end("ana")
        fenir.offline = false
        session.feed?.live.nudge()
        await until("she is out") { session.feed == nil }
        #expect(fenir.got.isEmpty && session.told != nil)
        await until("only that is left of hers") { saved.contains("Only on this phone") && !saved.contains("Secret of ana") }
    }

    @Test(.shows("account.end-session")) func whatWasNotSentWaitsForWhoWroteIt() async {
        await anaIsOutBeforeItWent()
        // Also while the app is closed.
        let later = session()
        later.open()
        #expect(later.feed == nil && saved.contains("Only on this phone"))
        await signIn("Ana", to: later)
        await until("it is sent") { fenir.got == ["ana: Only on this phone"] }
        await until("it is only in Fenir") { later.feed?.live.known.unsent.isEmpty == true }
    }

    @Test(.shows("account.end-session")) func whatWasNotSentNeverReachesSomeoneElse() async {
        await anaIsOutBeforeItWent()
        let next = session()
        next.open()
        await signIn("Ben", to: next)
        await until("Ben’s chat") { next.feed?.household.conversations.first?.messages.isEmpty == false }
        await until("nothing of Ana’s is left") { !saved.contains("Only on this phone") && !saved.contains("ana") }
        #expect(next.feed?.live.known.unsent.isEmpty == true && fenir.got.isEmpty)
        // Nor does it come back with her.
        next.signOut(server: URL(string: "http://fenir.local")!)
        await signIn("Ana", to: next)
        await until("Ana’s chat") { next.feed?.household.conversations.first?.messages.isEmpty == false }
        #expect(next.feed?.live.known.unsent.isEmpty == true && fenir.got.isEmpty)
    }

    /// Ana is signed out on another device while she records, and nobody has decided yet about what she said.
    private func anaIsOutWhileRecording() async throws -> Session {
        let session = session()
        await signIn("Ana", to: session)
        await until("Ana’s chat") { session.feed?.household.conversations.first?.messages.isEmpty == false }
        let saves = session.feed!.live.recordings
        try saves.write(Spoken(id: "hers", chat: "c-ana", started: 1000))
        try Data("Ana’s voice".utf8).write(to: saves.sound("hers"))
        fenir.end("ana")
        await until("she is out") { session.feed == nil }
        await until("only that is left of hers") { saved.contains("Ana’s voice") && !saved.contains("Secret of ana") }
        return session
    }

    @Test(.shows("account.end-session")) func aRecordingWaitsForWhoMadeIt() async throws {
        let session = try await anaIsOutWhileRecording()
        await signIn("Ana", to: session)
        let live = session.feed!.live
        #expect(live.leftSpoken().map(\.chat) == ["c-ana"] && live.recordings.size(of: "hers") > 0 && fenir.got.isEmpty)
    }

    @Test(.shows("household.isolation")) func aRecordingNeverReachesSomeoneElse() async throws {
        let session = try await anaIsOutWhileRecording()
        await signIn("Ben", to: session)
        #expect(session.feed!.live.leftSpoken().isEmpty && session.feed!.live.recordings.size(of: "hers") == 0)
        await until("her voice is off the phone") { !saved.contains("Ana’s voice") } // moved out of reach at once, and removed beside that
        // Nor does it come back with her.
        session.signOut(server: URL(string: "http://fenir.local")!)
        await signIn("Ana", to: session)
        #expect(session.feed!.live.leftSpoken().isEmpty && fenir.got.isEmpty)
    }

    /// The phone may be locked, or its disk in trouble. That says nothing about what is in it.
    @Test(.shows("account.end-session")) func anOutboxThatCantBeReadStays() async throws {
        let all = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: all) }
        for (person, outbox) in [("empty", #"{"unsent":[],"uploads":[]}"#), ("broken", "{")] {
            try FileManager.default.createDirectory(at: all.appending(path: person), withIntermediateDirectories: true)
            try Data(outbox.utf8).write(to: all.appending(path: "\(person)/unsent.json"))
        }
        // A folder in its place can't be read as a file.
        try FileManager.default.createDirectory(at: all.appending(path: "locked/unsent.json"), withIntermediateDirectories: true)
        for at in 0..<50 { try Data("x".utf8).write(to: all.appending(path: "locked/chat-\(at).json")) }
        try FileManager.default.createDirectory(at: all.appending(path: "gone-before"), withIntermediateDirectories: true)
        // Nor does one that can't be looked into go.
        try Data("x".utf8).write(to: all.appending(path: "closed"))
        Saves.keepUnsent(in: all)
        func left(_ folder: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: all.appending(path: folder).path)) ?? []).sorted() }
        await until("only what may be unsent is left") { left("locked") == ["unsent.json"] && left("") == ["broken", "closed", "locked"] }
        #expect(left("broken") == ["unsent.json"])
    }

    @Test func leavingWorksWithoutAConnection() async {
        let session = session()
        await signIn("Ana", to: session)
        fenir.offline = true
        var pages = 0, more: [String] = []
        (session.changed, session.toldMore) = ({ pages += 1 }, { more.append($0) })
        session.signOut(server: URL(string: "http://fenir.local")!)
        #expect(session.feed == nil && session.told == nil)
        await until("it says that Fenir doesn’t know") { session.told != nil }
        #expect(pages == 1 && more == [session.told], "whoever signs in by then keeps their page")
    }

    @Test func aSignInThatCantBeKeptIsTakenBack() async {
        let session = session(), gate = gate(session)
        ring.breaks = true
        gate.place = "fenir.local"
        gate.find()
        await until("the address is found") { gate.step == .signIn }
        (gate.name, gate.password) = ("Ana", "right for Ana")
        gate.signIn()
        await until("it says so") { gate.problem != nil }
        await until("the session is ended") { fenir.asked.contains("DELETE /v1/sign-in") }
        #expect(session.feed == nil && ring.binding == nil)
    }
}
