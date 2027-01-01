import Foundation
import Testing
@testable import Fenir

/// A server with one account, which answers as it is told to.
final class Keys: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _did: [String] = []
    private var _next: [Heard?] = []
    private var _signedIn = false
    var did: [String] { lock.withLock { _did } }
    /// What the next changes get, before the usual. Nil: no answer, though it got there.
    var next: [Heard?] { get { lock.withLock { _next } } set { lock.withLock { _next = newValue } } }
    var signedIn: Bool { get { lock.withLock { _signedIn } } set { lock.withLock { _signedIn = newValue } } }

    func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> { AsyncThrowingStream { _ in } }

    static func says(_ what: [String: Any], _ status: Int = 200) -> Heard { Heard(status: status, body: try! JSONSerialization.data(withJSONObject: what)) }
    static func account(_ id: String, _ more: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "kind": "key", "provider": "anthropic", "name": "Anthropic", "address": NSNull(), "key": "9f3a", "models": NSNull(), "pending": NSNull(), "share": NSNull()].merging(more) { $1 }
    }
    private func web(_ home: [String]) -> Heard {
        Self.says(["on": true, "service": "parallel", "limit": NSNull(), "today": 2, "month": 40, "note": "Parallel gets what a bot searches for.",
                   "owner": ["key": NSNull(), "searxng": NSNull(), "firecrawl": NSNull(), "home": home, "people": [["person": "p", "today": 2, "month": 40]]]])
    }

    func ask(_ method: String, _ path: String, headers _: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        let sent = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if method != "GET" {
            let first: [Heard?] = lock.withLock {
                _did.append("\(method) \(path) \(sent.keys.sorted().joined(separator: ","))")
                return _next.isEmpty ? [] : [_next.removeFirst()]
            }
            if let first = first.first { if let first { return first } else { throw URLError(.timedOut) } }
        }
        switch (method, path) {
        case ("GET", "/v1/accounts"): return Self.says(["accounts": [Self.account("a", ["pending": ["key": "77aa", "why": "Anthropic refused this key.", "again": NSNull()]])]])
        case ("GET", "/v1/chatgpt"): return Self.says(["allowed": true, "signedIn": signedIn, "others": false, "note": "It is your plan."])
        case ("GET", "/v1/claude"): return Self.says(["on": true, "signedIn": signedIn, "note": "It is your plan."])
        case ("POST", "/v1/accounts"): return Self.says(["account": Self.account(sent["id"] as! String)])
        case ("PUT", _) where path.hasPrefix("/v1/accounts/"): return Self.says(["account": Self.account(String(path.split(separator: "/")[2]), path.hasSuffix("share") ? ["share": ["limits": [], "fast": false]] : ["name": "Changed"])])
        case ("DELETE", "/v1/accounts/a"): return Self.says(["error": "It isn’t there."], 404)
        case ("DELETE", "/v1/chatgpt"): return Self.says(["revoked": false, "note": "Remove Fenir in ChatGPT’s settings too."])
        case ("GET", "/v1/web"): return web(["10.1.0.0/16"])
        case ("PUT", "/v1/web"): return web(sent["home"] as? [String] ?? [])
        default: return Self.says([:])
        }
    }
}

@MainActor struct ProvidersTests {
    private let keys = Keys()
    private func providers() -> Providers {
        let live = Live(me: Wire.Me(person: "ana", name: "Ana", role: "owner", session: "s"), asker: Asker(way: keys, secret: "x"), saves: Saves(person: "ana", in: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)))
        return Providers(live: live)
    }

    @Test(.shows("models.keys")) func aKeyIsAddedOnceAlsoWhenTheAnswerIsLost() async throws {
        let all = providers()
        try await all.load()
        #expect(all.accounts?.first?.pending?.why == "Anthropic refused this key.")
        var adding = Providers.Adding()
        keys.next = [nil]
        let first: [String: JSON] = ["kind": .text("key"), "provider": .text("anthropic"), "key": .text("one")]
        await #expect(throws: NoAnswer.self) { try await all.add(first, &adding) }
        #expect(all.accounts?.count == 1)
        // It was changed since then, and what is there may be the one before.
        let one = try await all.add(first.merging(["key": .text("two")]) { $1 }, &adding)
        #expect(one.name == "Changed" && all.accounts?.count == 2)
        #expect(keys.did == ["POST /v1/accounts id,key,kind,provider", "POST /v1/accounts id,key,kind,provider", "PUT /v1/accounts/\(one.id) key,provider"])
    }

    @Test(.shows("models.keys")) func aRefusedKeyChangesNothing() async throws {
        let all = providers()
        try await all.load()
        let before = all.accounts
        keys.next = [Keys.says(["error": "Anthropic refused this key."], 400)]
        do {
            try await all.change("a", ["key": .text("bad")])
            Issue.record("it was refused")
        } catch { #expect(error.inWords == "Anthropic refused this key.") }
        #expect(all.accounts == before)
        try await all.remove("a") // which went meanwhile, from another device
        #expect(all.accounts == [])
    }

    @Test func whatIsTakenOutIsSentAsNothing() throws {
        let sent = try JSONEncoder().encode(["key": JSON.null, "models": .list(["m"]), "on": .yes(true), "limit": .number(5)])
        let read = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(read["key"] is NSNull && read["models"] as? [String] == ["m"] && read["on"] as? Bool == true && read["limit"] as? Int == 5)
    }

    @Test(.shows("chatgpt.sign-in")) func aSignInWhoseAnswerWasLostStillCounts() async throws {
        let all = providers()
        try await all.load()
        keys.next = [Keys.says(["error": "This sign-in is over."], 400), Keys.says(["error": "This sign-in is over."], 400)]
        await #expect(throws: Refused.self) { try await all.finishChatGPT("http://localhost:1455/auth/callback?code=c") }
        keys.signedIn = true
        try await all.finishChatGPT("http://localhost:1455/auth/callback?code=c")
        #expect(all.chatgpt?.signedIn == true)
        #expect(try await all.signOutOfChatGPT() == "Remove Fenir in ChatGPT’s settings too." && all.chatgpt?.signedIn == false)
    }

    @Test(.shows("chatgpt.sign-in")) func onlyTheEndOfThisSignInIsTaken() throws {
        let page = try #require(URL(string: "https://auth.openai.com/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fauth%2Fcallback&state=s1"))
        let landing = try #require(Landing(page))
        #expect(landing.port == 1455)
        #expect(landing.address("GET /auth/callback?code=c%2B1&state=s1 HTTP/1.1\r\nHost: localhost:1455\r\n\r\n") == "http://localhost:1455/auth/callback?code=c%2B1&state=s1")
        for other in ["GET /auth/callback?code=c&state=s2 HTTP/1.1", "GET /auth/callback?code=c HTTP/1.1", "GET /else?state=s1 HTTP/1.1", "POST /auth/callback?code=c&state=s1 HTTP/1.1", "GET http://evil.example/auth/callback?state=s1 HTTP/1.1", "GET", ""] {
            #expect(landing.address(other + "\r\n\r\n") == nil, "\(other)")
        }
        // Nothing but this phone is listened on.
        #expect(Landing(try #require(URL(string: "https://auth.openai.com/?redirect_uri=https%3A%2F%2Felse.example%2Fback&state=s1"))) == nil)
    }

    @Test func networksAreAddedToWhatCountsNow() async throws {
        let all = providers()
        try await all.loadWeb()
        try await all.changeHome { $0 + ["10.2.0.0/16"] }
        #expect(all.web?.owner?.home == ["10.1.0.0/16", "10.2.0.0/16"] && keys.did == ["PUT /v1/web home,was"])
    }
}
