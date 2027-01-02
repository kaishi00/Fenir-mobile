import Foundation
import Testing
@testable import Fenir

extension Streams {
    func connect() async throws {}
    func mark() async -> Mark? { nil }
    func drop(ifNothingSince _: Mark) async {}
}

/// A server at the other end, which answers in parts of any size, or stops in the middle.
private final class FakeStreams: Streams, @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [String] = [], _drops = 0
    var asked: [String] { lock.withLock { _asked } }
    var drops: Int { lock.withLock { _drops } }
    private let answer: String, size: Int, hangs: Bool
    init(_ answer: String, size: Int = 7, hangs: Bool = false) { (self.answer, self.size, self.hangs) = (answer, size, hangs) }

    func ask(_ request: Data, mayGo: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data {
        guard mayGo() else { throw CancellationError() }
        lock.withLock { _asked.append(String(decoding: request, as: UTF8.self)) }
        let rest = Rest(Data(answer.utf8))
        return { [size, hangs] in
            let part = rest.next(size)
            // Like one that doesn't hear that nobody wants it any more.
            if part.isEmpty, hangs { await withCheckedContinuation { on in DispatchQueue.global().asyncAfter(deadline: .now() + 2) { on.resume() } } }
            return part
        }
    }
    func moved() async {}
    func drop() async { lock.withLock { _drops += 1 } }

    private final class Rest: @unchecked Sendable {
        private let lock = NSLock()
        private var left: Data
        init(_ all: Data) { left = all }
        func next(_ size: Int) -> Data { lock.withLock { let some = Data(left.prefix(size)); left = Data(left.dropFirst(size)); return some } }
    }
}

struct FarWayTests {
    private let chunked = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nid: 1\r\n6;x=y\r\n\ndata:\r\n0\r\n\r\n"

    @Test(arguments: [1, 2, 7, 1000]) func anAnswerIsReadInWhateverPartsItComes(_ size: Int) async throws {
        let way = FarWay(FakeStreams(chunked, size: size))
        let heard = try await way.ask("GET", "/v1/x", headers: [:], body: nil, within: 5)
        #expect(heard.status == 200 && heard.body == Data("id: 1\ndata:".utf8) && heard.headers["content-type"] == "text/event-stream")
        var got = Data(), began: [String] = []
        for try await piece in way.listen("/v1/updates", headers: [:]) {
            switch piece {
            case .began(let status, let type): began.append("\(status) \(type)")
            case .bytes(let data): got += data
            }
        }
        #expect(began == ["200 text/event-stream"] && got == Data("id: 1\ndata:".utf8))
    }

    @Test func aRequestSaysAllThatItShould() async throws {
        let streams = FakeStreams("HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n")
        #expect(try await FarWay(streams).ask("POST", "/v1/x", headers: ["authorization": "Bearer s", "accept-language": "de\r\nx: y"], body: Data("{}".utf8), within: 5).status == 204)
        #expect(streams.asked == ["POST /v1/x HTTP/1.1\r\nhost: fenir\r\nconnection: close\r\ncontent-length: 2\r\naccept-language: dex: y\r\nauthorization: Bearer s\r\n\r\n{}"])
    }

    /// Half of an answer is none, and half of a file never looks like the file.
    @Test func whatBreaksOffIsntTakenForWhole() async throws {
        let way = FarWay(FakeStreams("HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\nonly some"))
        await #expect(throws: Http.Broken.self) { _ = try await way.ask("GET", "/", headers: [:], body: nil, within: 5) }
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        await #expect(throws: Http.Broken.self) { _ = try await way.load("/file", headers: [:], to: file) }
        #expect(!FileManager.default.fileExists(atPath: file.path) && !FileManager.default.fileExists(atPath: file.path + ".part"))
        #expect(try await FarWay(FakeStreams("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nfile")).load("/file", headers: [:], to: file) == 200)
        #expect(try String(contentsOf: file, encoding: .utf8) == "file")
        try FileManager.default.removeItem(at: file)
        #expect(try await FarWay(FakeStreams("HTTP/1.1 404 Not Found\r\nContent-Length: 2\r\n\r\n{}")).load("/file", headers: [:], to: file) == 404)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func whatNeverLeftIsKnown() async throws {
        final class None: Streams { func ask(_: Data, mayGo _: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data { throw CocoaError(.fileNoSuchFile) }; func moved() async {}; func drop() async {} }
        await #expect(throws: FarWay.NotSent.self) { _ = try await FarWay(None()).ask("POST", "/v1/approvals/a", headers: [:], body: nil, within: 5) }
    }

    /// Fenir started anew: the phone finds out with the first request that gets no answer.
    @Test func aRequestWithoutAnAnswerHasTheConnectionLookedAt() async throws {
        final class Counted: Streams, @unchecked Sendable {
            private let inner: FakeStreams, lock = NSLock()
            private var _since: [Mark] = []
            var since: [Mark] { lock.withLock { _since } }
            init(_ inner: FakeStreams) { self.inner = inner }
            func ask(_ request: Data, mayGo: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data { try await inner.ask(request, mayGo: mayGo) }
            func moved() async {}
            func drop() async {}
            func mark() async -> Mark? { Mark(connection: 3, arrived: 7) }
            func drop(ifNothingSince mark: Mark) async { lock.withLock { _since.append(mark) } }
        }
        let dead = Counted(FakeStreams("", hangs: true)), well = Counted(FakeStreams(chunked))
        await #expect(throws: FarWay.Silent.self) { _ = try await FarWay(dead).ask("GET", "/", headers: [:], body: nil, within: 0.05) }
        #expect(dead.since == [Mark(connection: 3, arrived: 7)])
        // Nobody has to wait for the end of a longer one.
        let long = Counted(FakeStreams("", hangs: true)), asks = Task { try? await FarWay(long, gone: .milliseconds(20)).ask("GET", "/", headers: [:], body: nil, within: 60) }
        await until("it is looked at") { !long.since.isEmpty }
        asks.cancel()
        _ = try await FarWay(well).ask("GET", "/", headers: [:], body: nil, within: 5)
        #expect(well.since.isEmpty)
    }

    /// The connection is there just when nobody waits for it any more. Then it is sent or said not to be, never both.
    @Test func whatIsSaidNotToBeSentNeverIs() async throws {
        final class Slow: Streams, @unchecked Sendable {
            private let lock = NSLock(), opens: @Sendable () async -> Void, breaks: Bool
            private var _sent = false, _isOver = false
            var sent: Bool { lock.withLock { _sent } }
            var isOver: Bool { lock.withLock { _isOver } }
            init(breaks: Bool = false, opens: @escaping @Sendable () async -> Void) { (self.opens, self.breaks) = (opens, breaks) }
            // Like a connection that doesn't hear that nobody wants it any more.
            func ask(_: Data, mayGo: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data {
                await Task.detached { [opens] in await opens() }.value
                let goes = mayGo()
                lock.withLock { (_sent, _isOver) = (goes, true) }
                if breaks { throw CocoaError(.fileReadUnknown) }
                return { Data() }
            }
            func moved() async {}
            func drop() async {}
        }
        func isSaidNotSent(_ streams: Slow, silence: Duration = .milliseconds(20)) async -> Bool {
            do { for try await _ in FarWay(streams, silence: silence).listen("/x", headers: [:]) {} } catch { return error is FarWay.NotSent }
            return false
        }
        // It only opens once that was said.
        let said = First<Bool>(), late = Slow { _ = try? await said.value() }
        #expect(await isSaidNotSent(late))
        said.end(.success(true))
        await until("it would have gone") { late.isOver }
        #expect(!late.sent)
        let begun = Slow(breaks: true) {}
        #expect(await !isSaidNotSent(begun, silence: .seconds(60)) && begun.sent)
        for _ in 0..<60 {
            let close = Slow { try? await Task.sleep(for: .milliseconds(20)) }
            let said = await isSaidNotSent(close)
            await until("it is over") { close.isOver }
            #expect(said != close.sent)
        }
    }

    /// A phone that slept doesn't know that its connection is dead, and what reads from it may never say so.
    @Test func aSilentConnectionIsGivenUp() async throws {
        let streams = FakeStreams("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\na\r\n", hangs: true), way = FarWay(streams, silence: .milliseconds(60))
        let start = ContinuousClock.now
        await #expect(throws: FarWay.Silent.self) { for try await _ in way.listen("/v1/updates", headers: [:]) {} }
        #expect(ContinuousClock.now - start < .seconds(1))
        await until("the connection is dropped") { streams.drops == 1 }
        await #expect(throws: FarWay.Silent.self) { _ = try await way.ask("GET", "/", headers: [:], body: nil, within: 0.05) }
    }
}

/// A house whose Fenir can be asked without encryption who it is. Anything else that reaches it that way is written down.
private final class Plain: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [String] = [], house: [[String: Any]]
    var asked: [String] { lock.withLock { _asked } }
    init(_ house: [String: Any]...) { self.house = house }
    func ask(_ method: String, _ path: String, headers _: [String: String], body _: Data?, within _: TimeInterval) async throws -> Heard {
        try lock.withLock {
            _asked.append("\(method) \(path)")
            let now = house.count > 1 ? house.removeFirst() : house[0]
            return Heard(status: 200, body: try JSONSerialization.data(withJSONObject: now))
        }
    }
    func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> { AsyncThrowingStream { $0.finish() } }
}

struct HomeAddressTests {
    private let key = String(repeating: "ab", count: 32)
    private let numbers: @Sendable (String) async -> [String] = { _ in ["192.168.1.20"] }

    @Test func aTypedHomeAddressLeadsToTheEncryptedWay() async throws {
        let plain = Plain(["setUp": true, "key": NSNull(), "port": NSNull()], ["setUp": true, "key": key, "port": 45871])
        let typed = try #require(URL(string: "http://fenir.local:8420"))
        let found = try #require(try await Address.find([typed], way: { _ in plain }, numbers: numbers, patience: .milliseconds(400)))
        let link = try #require(found.place.link)
        #expect(link.key == key && link.at == ["192.168.1.20:45871"] && link.address == "http://fenir.local:8420" && found.isSetUp)
        #expect(found.place.forBrowsers?.absoluteString == "http://fenir.local:8420")
        #expect(Set(plain.asked) == ["GET /v1/house"])
    }

    @Test func oneThatIsntOpenYetIsSaid() async throws {
        let plain = Plain(["setUp": true, "key": NSNull(), "port": NSNull()])
        await #expect(throws: Address.NotOpen.self) { _ = try await Address.find([URL(string: "http://192.168.1.20:8420")!], way: { _ in plain }, numbers: numbers, patience: .milliseconds(40)) }
        let wrong = Plain(["setUp": true, "key": "not a key", "port": 1])
        await #expect(throws: Address.NotOpen.self) { _ = try await Address.find([URL(string: "http://192.168.1.20:8420")!], way: { _ in wrong }, numbers: numbers, patience: .milliseconds(40)) }
    }

    /// It says where its encrypted way is, and nothing answers there.
    @Test func oneWhoseEncryptedWayIsHeldBackIsSaid() async throws {
        let plain = Plain(["setUp": true, "key": key, "port": 45871]), closed = TwoPeople()
        closed.offline = true
        await #expect(throws: Address.NotOpen.self) { _ = try await Address.find([URL(string: "http://192.168.1.20:8420")!], way: { $0.link == nil ? plain as any Way : closed }, numbers: numbers, patience: .milliseconds(40)) }
    }

    /// Only the phone itself may be asked without encryption. A name can lead anywhere, however it begins.
    @Test func aNameThatLooksLikeThePhoneIsnt() async throws {
        for here in ["localhost", "127.0.0.1", "127.3.2.1", "[::1]"] { #expect(Address.isHere(here), "\(here)") }
        for other in ["127.home.local", "127.0.0.1.local", "127.0.0", "127", "localhost.local", "192.168.1.20"] { #expect(!Address.isHere(other), "\(other)") }
        let plain = Plain(["setUp": true, "key": key, "port": 45871]), home = TwoPeople()
        let found = try await Address.find([URL(string: "http://127.home.local:8420")!], way: { $0.link == nil ? plain as any Way : home }, numbers: numbers, patience: .milliseconds(40))
        #expect(found?.place.link?.key == key)
    }

    @Test func whatAnInstallerShowsIsRead() throws {
        let link = try Address("http://192.168.1.20:8420/start#K7Q2-M4.\(key).45871")
        #expect(link.isStart && link.code == "K7Q2-M4")
        let place = try #require(link.places.first?.link)
        #expect(link.places.count == 1 && place.key == key && place.at == ["192.168.1.20:45871"] && place.code == nil)
        let short = try Address("http://192.168.1.20:8420/start#K7Q2-M4")
        #expect(short.isStart && short.code == "K7Q2-M4" && short.places.map(\.absoluteString) == ["http://192.168.1.20:8420"])
        let app = try Address("fenir://open#k=\(key)&a=192.168.1.20%3A45871&u=http%3A%2F%2F192.168.1.20%3A8420&c=abc")
        #expect(app.code == "abc" && !app.isStart && app.places.first?.link?.at == ["192.168.1.20:45871"])
        #expect(throws: Address.Trouble.unencrypted) { try Address("fenir://open#u=http%3A%2F%2Ffenir.example.com&c=abc") }
    }

    @Test func itsKeyCountsAlsoWithAName() async throws {
        for typed in ["http://fenir.local:8420/start#K7Q2.\(key).45871", "fenir.local/start#K7Q2.\(key).45871"] {
            let link = try Address(typed)
            #expect(link.key == key && link.places.map(\.absoluteString) == ["http://fenir.local:8420"])
            let other = Plain(["setUp": false, "key": String(repeating: "cd", count: 32), "port": 45871]), home = TwoPeople()
            await #expect(throws: Address.NotOpen.self) { _ = try await Address.find(link.places, way: { $0.link == nil ? other as any Way : home }, numbers: numbers, key: link.key, patience: .milliseconds(40)) }
        }
        let was = try #require(AppLink(key: String(repeating: "cd", count: 32), at: ["192.168.1.9:1"]).place)
        #expect(try await Address.find([was], way: { _ in TwoPeople() }, key: key) == nil, "one from before isn't the one of the code")
        #expect(try Address("192.168.1.20:8420/start#K7Q2.\(key).45871").places.first?.link?.address == "http://192.168.1.20:8420")
        #expect(throws: Address.Trouble.unreadable) { try Address("http://fenir.local:8420/start#K7Q2.short.45871") }
    }

    /// Someone else answers at the address that this phone had: nobody is asked for a password.
    @MainActor @Test func anotherFenirAtTheSameAddressIsSaid() async throws {
        let was = try #require(AppLink(key: String(repeating: "cd", count: 32), at: ["192.168.1.9:1"], address: "http://fenir.local:8420").place)
        let plain = Plain(["setUp": true, "key": key, "port": 45871]), home = TwoPeople(), gone = TwoPeople(), isNew = key
        gone.offline = true
        var saved: String?
        let gate = Gate(before: was.absoluteString, device: "iPhone", way: { $0.link == nil ? plain as any Way : $0.link?.key == isNew ? home : gone }, numbers: numbers, patience: .milliseconds(40), remember: { saved = $0 }) { _, _, _, _ in }
        #expect(gate.place == "http://fenir.local:8420")
        gate.find()
        await until("it is said") { gate.problem != nil }
        #expect(gate.step == .place && saved == nil)
        gate.find()
        await until("they want the new one") { gate.step == .signIn }
        #expect(saved.flatMap { URL(string: $0) }?.link?.key == key)
    }

    /// The one that this phone knew is off, and something answers at its address for browsers, without saying who it is.
    @MainActor @Test func oneThatCantBeToldFromAnotherIsSaid() async throws {
        let was = try #require(AppLink(key: key, at: ["192.168.1.9:1"], address: "https://fenir.example.com").place)
        let other = TwoPeople(), gone = TwoPeople()
        gone.offline = true
        var saved: String?
        let gate = Gate(before: was.absoluteString, device: "iPhone", way: { $0.link == nil ? other : gone }, numbers: numbers, patience: .milliseconds(40), remember: { saved = $0 }) { _, _, _, _ in }
        gate.find()
        await until("it is said") { gate.problem != nil }
        #expect(gate.step == .place && saved == nil)
        gone.offline = false
        gate.find()
        await until("they want it anyway") { gate.step == .signIn }
        #expect(saved == "https://fenir.example.com")
    }

    @Test(.shows("away.found")) func whatIsAnnouncedAtHomeIsRead() throws {
        let other = String(repeating: "cd", count: 32)
        let mine = try #require(Nearby(service: "Fenir abababab", ["key": key, "name": "home\nserver\u{0}", "fresh": "1"]))
        #expect(mine.name == "homeserver" && mine.isFresh && mine.key == key)
        #expect(Nearby(service: "x", ["key": "short", "name": "a"]) == nil && Nearby(service: "x", ["name": "a"]) == nil)
        let nameless = try #require(Nearby(service: "y", ["key": other]))
        #expect(nameless.name == "Fenir" && !nameless.isFresh)
        #expect(Nearby.list([mine, nameless, mine]).map(\.key) == [other, key])
        let link = try #require(mine.place(at: ["192.168.1.20:8420"])?.link)
        #expect(link.name == "homeserver" && link.key == key && link.at == ["192.168.1.20:8420"] && link.address == nil)
    }

    /// Nobody types an address for one that says it is there, nor the next time.
    @MainActor @Test(.shows("away.found")) func oneNearbyIsATapAway() async throws {
        let home = TwoPeople(), one = try #require(Nearby(service: "Fenir abababab", ["key": key, "name": "Ana's computer"])), gone = try #require(Nearby(service: "gone", ["key": String(repeating: "cd", count: 32), "name": "old"]))
        // The other one goes off after it was listed.
        let off = Flag()
        let around = Around(look: { AsyncStream { $0.yield([one, gone]) } }, at: { $0 == one || !off.isOn ? ["192.168.1.20:8420"] : [] })
        var saved: String?
        func gate(_ before: String?) -> Gate { Gate(before: before, device: "iPhone", way: { _ in home }, numbers: numbers, patience: .milliseconds(40), around: around, remember: { saved = $0 }) { _, _, _, _ in } }
        let first = gate(nil), looks = Task { await first.lookNearby() }
        await until("they are there") { first.nearby == [one, gone] }
        off.isOn = true
        first.choose(gone)
        await until("it is said") { first.problem != nil && first.busy == nil }
        #expect(first.step == .place && saved == nil && !first.knows(one))
        first.choose(one)
        await until("it asks who they are") { first.step == .signIn }
        #expect(first.place == "Ana's computer" && saved.flatMap { URL(string: $0) }?.link?.key == key)
        looks.cancel()
        await until("an old list doesn't stay") { first.nearby.isEmpty }
        let next = gate(saved), other = try #require(Nearby(service: "z", ["key": String(repeating: "ef", count: 32), "name": "a new one", "fresh": "1"]))
        #expect(next.place == "Ana's computer" && next.knows(one))
        let all = Around(look: { AsyncStream { $0.yield([gone, other, one]) } }, at: { _ in ["192.168.1.20:8420"] }), last = Gate(before: saved, device: "iPhone", around: all) { _, _, _, _ in }, sees = Task { await last.lookNearby() }
        await until("the one from last time is first") { last.around == [one, other, gone] }
        sees.cancel()
        next.find()
        await until("it is found by what stands there") { next.step == .signIn }
    }

    /// At home it is found by itself, and from elsewhere by what the invitation said.
    @MainActor @Test func choosingItAtHomeKeepsHowItIsReachedFromElsewhere() async throws {
        let home = TwoPeople(), one = try #require(Nearby(service: "a", ["key": key, "name": "homeserver"])), other = try #require(Nearby(service: "b", ["key": String(repeating: "cd", count: 32), "name": "other"]))
        let before = "fenir://open#k=\(key)&r=https%3A%2F%2Frelay.example.com&a=192.168.1.9%3A1&u=https%3A%2F%2Ffenir.example.com"
        for (chosen, keeps) in [(one, true), (other, false)] {
            var saved: String?
            let gate = Gate(before: before, device: "iPhone", way: { _ in home }, numbers: numbers, around: Around(look: { AsyncStream { $0.finish() } }, at: { _ in ["192.168.1.20:8420"] }), remember: { saved = $0 }) { _, _, _, _ in }
            gate.choose(chosen)
            await until("it asks who they are") { gate.step == .signIn }
            let link = try #require(saved.flatMap { URL(string: $0) }?.link)
            #expect(link.key == chosen.key && link.at == ["192.168.1.20:8420"])
            #expect(link.relay == (keeps ? "https://relay.example.com" : nil) && link.address == (keeps ? "https://fenir.example.com" : nil))
        }
    }

    private final class Flag: @unchecked Sendable { private let lock = NSLock(); private var on = false; var isOn: Bool { get { lock.withLock { on } } set { lock.withLock { on = newValue } } } }

    /// It crashed, and stays announced for two minutes, without another word.
    @MainActor @Test func oneThatDoesntAnswerLeavesTheList() async throws {
        let all = try ["ab", "cd"].map { try #require(Nearby(service: $0, ["key": String(repeating: $0, count: 32), "name": $0])) }
        let off = Flag(), answered = Flag()
        let gate = Gate(device: "iPhone", around: Around(look: { AsyncStream { $0.yield(all) } }, at: { one in
            guard one == all[0] || !off.isOn else { return [] }
            if one == all[1] { answered.isOn = true }
            return ["192.168.1.20:8420"]
        }), every: .milliseconds(5)) { _, _, _, _ in }, looks = Task { await gate.lookNearby() }
        defer { looks.cancel() }
        await until("both are there, and answered") { gate.nearby == all && answered.isOn }
        off.isOn = true
        await until("only the one that answers is left") { gate.nearby == [all[0]] }
        off.isOn = false
        await until("it is back") { gate.nearby == all }
    }

    @MainActor @Test(.shows("away.scan")) func aScannedCodeGoesOnByItself() async throws {
        let home = TwoPeople()
        home.isNew = true
        let gate = Gate(device: "iPhone", way: { _ in home }, numbers: numbers) { _, _, _, _ in }
        for other in ["WIFI:T:WPA;S:home;;", "https://example.com", "https://example.com/menu#drinks", "https://example.com/join#welcome", "https://example.com/start#WELCOME", "homeserver"] {
            gate.take(other)
            #expect(gate.problem != nil && gate.step == .place && gate.place.isEmpty && gate.busy == nil, "\(other)")
        }
        #expect(home.asked.isEmpty)
        for its in ["https://fenir.example.com/join#\(String(repeating: "aB3_-", count: 9).prefix(43))", "https://fenir.example.com/join#ABCD-EFGH-2345", "http://192.168.1.20:8420/start#ABCDEFGH2345"] { #expect(try Address(its).hasFenirsCode, "\(its)") }
        let invited = TwoPeople(), joins = Gate(device: "iPhone", way: { _ in invited }, numbers: numbers) { _, _, _, _ in }
        joins.take("https://fenir.example.com/join#ABCD-EFGH-2345")
        await until("the invitation is looked up") { invited.asked.contains("POST /v1/join/look") && joins.place == "https://fenir.example.com" }
        gate.take("http://192.168.1.20:8420/start#ABCDEFGH2345.\(key).45871")
        await until("it asks who they are") { gate.step == .yourself }
        gate.take("https://fenir.example.com")
        #expect(gate.step == .yourself, "a late one changes nothing")
    }

    /// The path of a request goes on the server's URL, and its key stays.
    @Test func aRequestToItKeepsWhereItGoes() throws {
        let place = try #require(AppLink(key: key, at: ["[fd00::1]:9"], address: "http://fenir.local:8420").place), asked = place.appending(path: "v1/approvals/a")
        #expect(place.link?.inviting("abc")?.link?.code == "abc")
        let named = try #require(AppLink(key: key, at: ["[fd00::1]:9"], name: "Ana's computer").inviting("abc")?.link)
        #expect(named.name == nil && named.key == key && named.code == "abc")
        #expect(asked.link?.place == place && asked.path() == "/v1/approvals/a")
    }

    /// The password goes the encrypted way, and nowhere else.
    @MainActor @Test func noPasswordGoesThroughTheHomeUnencrypted() async throws {
        let plain = Plain(["setUp": true, "key": key, "port": 45871]), home = TwoPeople()
        var server: URL?
        let gate = Gate(device: "iPhone", way: { $0.link == nil ? plain as any Way : home }, numbers: numbers) { _, at, _, _ in server = at }
        gate.place = "http://fenir.local:8420"
        gate.find()
        await until("it is found") { gate.step == .signIn }
        (gate.name, gate.password) = ("Ana", "right for Ana")
        gate.signIn()
        await until("they are in") { server != nil }
        #expect(server?.link?.key == key)
        #expect(plain.asked == ["GET /v1/house"])
    }

    /// Scanned right after installing: nothing is left to type but who they are.
    @MainActor @Test func aNewFenirIsSetUpFromItsCode() async throws {
        let home = TwoPeople()
        home.isNew = true
        var person: String?
        let gate = Gate(device: "iPhone", way: { _ in home }, numbers: numbers) { me, _, _, _ in person = me.person }
        gate.place = "http://192.168.1.20:8420/start#K7Q2.\(key).45871"
        gate.find()
        await until("it asks who they are") { gate.step == .yourself }
        #expect(gate.place == "http://192.168.1.20:8420", "the code isn't left to see")
        (gate.name, gate.newPassword) = ("Ana", "a good long one")
        gate.setUp()
        await until("they are in") { person == "ana" }
    }
}

struct EitherWayTests {
    /// One that is connected once it is let, and never before.
    private final class Gated: Streams, @unchecked Sendable {
        private let lock = NSLock(), inner = FakeStreams("HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nfar")
        private var _isOpen = false, _dials = 0
        var isOpen: Bool { get { lock.withLock { _isOpen } } set { lock.withLock { _isOpen = newValue } } }
        var dials: Int { lock.withLock { _dials } }
        func ask(_ request: Data, mayGo: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data {
            guard isOpen else { throw CocoaError(.fileNoSuchFile) }
            return try await inner.ask(request, mayGo: mayGo)
        }
        func connect() async throws {
            lock.withLock { _dials += 1 }
            // Nobody is left to open it once its test is over.
            let end = ContinuousClock.now + .seconds(60)
            while !isOpen, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(2)) }
        }
        func moved() async {}
        func drop() async {}
        func mark() async -> Mark? { isOpen ? Mark(connection: 1, arrived: 1) : nil }
    }
    /// Says that it is connected, and isn't.
    private final class Dead: Streams, @unchecked Sendable {
        func ask(_: Data, mayGo _: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data { throw CocoaError(.fileNoSuchFile) }
        func connect() async throws {}
        func moved() async {}
        func drop() async {}
        func mark() async -> Mark? { Mark(connection: 1, arrived: 1) }
    }
    private struct Near: Way {
        var fails: URLError.Code?
        var after: String?
        var then: @Sendable () -> Void = {}
        func ask(_: String, _: String, headers _: [String: String], body _: Data?, within _: TimeInterval) async throws -> Heard {
            if let fails { throw URLError(fails) }
            return Heard(status: 200, body: Data("address".utf8))
        }
        func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
            AsyncThrowingStream {
                if let fails {
                    then()
                    if let after { $0.yield(.bytes(Data(after.utf8))) }
                    return $0.finish(throwing: URLError(fails))
                }
                $0.yield(.bytes(Data("address".utf8)))
                $0.finish()
            }
        }
    }
    private func heard(_ way: EitherWay) async throws -> String { String(decoding: try await way.ask("GET", "/", headers: [:], body: nil, within: 5).body, as: UTF8.self) }

    @Test func theOwnersAddressStandsInUntilTheKeyedWayIsThere() async throws {
        let far = Gated(), way = EitherWay(FarWay(far), patience: .milliseconds(30)) { Near() }
        #expect(try await heard(way) == "address")
        way.patience = .seconds(60)
        let start = ContinuousClock.now
        #expect(try await heard(way) == "address", "nobody waits for it again")
        #expect(ContinuousClock.now - start < .seconds(30) && far.dials >= 1)
        for _ in 1...20 { _ = try await heard(way) }
        #expect(far.dials <= 2, "the first one, and one that goes on behind all others")
        var got = Data()
        for try await piece in way.listen("/", headers: [:]) { if case .bytes(let some) = piece { got += some } }
        #expect(got == Data("address".utf8))
        far.isOpen = true
        #expect(try await heard(way) == "far")
    }

    /// Where requests go from then on is only taken from the one that has the key.
    @Test func theOwnersAddressNeverSaysWhereToGo() async throws {
        let far = Gated(), way: any Way = EitherWay(FarWay(far), patience: .milliseconds(10)) { Near() }
        await #expect(throws: FarWay.NotSent.self) { _ = try await way.surest.ask("GET", "/v1/away", headers: [:], body: nil, within: 1) }
        far.isOpen = true
        #expect(try await way.surest.ask("GET", "/v1/away", headers: [:], body: nil, within: 5).body == Data("far".utf8))
    }

    @Test func withoutAnAddressItIsOnlyTheKeyedWay() async throws {
        await #expect(throws: FarWay.NotSent.self) { _ = try await heard(EitherWay(FarWay(Gated())) { nil }) }
    }

    /// The connection died without a word, and nothing was sent over it.
    @Test func whatWasntSentTheKeyedWayGoesTheOther() async throws {
        #expect(try await heard(EitherWay(FarWay(Dead())) { Near() }) == "address")
    }

    /// Nothing is there, and the updates come the keyed way as soon as that is open.
    @Test func updatesDontEndWithAnAddressThatIsGone() async throws {
        let far = Gated(), way = EitherWay(FarWay(far), patience: .milliseconds(10)) { Near(fails: .cannotFindHost, then: { far.isOpen = true }) }
        var got = Data()
        for try await piece in way.listen("/", headers: [:]) { if case .bytes(let some) = piece { got += some } }
        #expect(got == Data("far".utf8))
    }

    /// Half of an update, and the next one right behind it, would be neither.
    @Test func whatBrokeOffDoesntGoOnTheOtherWay() async throws {
        let far = Gated(), way = EitherWay(FarWay(far), patience: .milliseconds(10)) { Near(fails: .notConnectedToInternet, after: "half", then: { far.isOpen = true }) }
        var got = Data()
        await #expect(throws: URLError.self) { for try await piece in way.listen("/", headers: [:]) { if case .bytes(let some) = piece { got += some } } }
        #expect(got == Data("half".utf8))
    }

    /// Who left while it was being made says nothing of whether it can be.
    @Test func whoDoesntWaitDoesntCount() async throws {
        let far = Gated(), way = EitherWay(FarWay(far), patience: .seconds(60)) { Near() }
        let left = Task { try await heard(way) }
        await until("it is being made") { far.dials == 1 }
        left.cancel()
        await #expect(throws: CancellationError.self) { _ = try await left.value }
        // The next one waits for it as if nobody had been there.
        let next = Task { try await heard(way) }
        await until("it is being made again") { far.dials == 2 }
        far.isOpen = true
        #expect(try await next.value == "far")
    }

    /// It gave up on the network from before, and the phone is on another one by then.
    @Test func whatWasTriedOnAnotherNetworkDoesntCount() async throws {
        let far = Gated(), way = EitherWay(FarWay(far), patience: .milliseconds(200)) { Near() }
        let old = Task { try await heard(way) }
        await until("it is being made") { far.dials == 1 }
        await way.moved()
        #expect(try await old.value == "address")
        way.patience = .seconds(60)
        let next = Task { try await heard(way) }
        await until("it is being made again") { far.dials == 2 }
        far.isOpen = true
        #expect(try await next.value == "far")
    }

    /// What may have arrived is never sent again the other way.
    @Test func onlyWhatWasntSentGoesTheOtherWay() async throws {
        await #expect(throws: FarWay.NotSent.self) { _ = try await heard(EitherWay(FarWay(Gated()), patience: .milliseconds(10)) { Near(fails: .cannotFindHost) }) }
        await #expect(throws: URLError.self) { _ = try await heard(EitherWay(FarWay(Gated()), patience: .milliseconds(10)) { Near(fails: .timedOut) }) }
    }

    @Test func onlyWhatCanBeUsedIsLearned() throws {
        let key = String(repeating: "ab", count: 32), server = try #require(AppLink(key: key, at: ["192.168.1.20:8420"]).place)
        let said = try #require(Learned(Wire.Away(key: key, relay: "https://relay.example.com", address: "https://fenir.example.ts.net", at: ["192.168.1.20:8420", "nowhere"]), for: server))
        #expect(said.relay == "https://relay.example.com" && said.at == ["192.168.1.20:8420"] && said.address?.host() == "fenir.example.ts.net")
        let plain = try #require(Learned(Wire.Away(key: nil, relay: "http://relay.example.com", address: "http://fenir.example.com", at: nil), for: server))
        #expect(plain.relay == nil && plain.address == nil && plain.at.isEmpty)
        #expect(Learned(Wire.Away(key: String(repeating: "cd", count: 32), relay: nil, address: "https://other.example.com", at: nil), for: server) == nil)
        #expect(try Learned(Wire.Away(key: key, relay: nil, address: nil, at: nil), for: #require(URL(string: "https://fenir.example.com"))) == nil)
    }
}
