import Foundation
import Testing
@testable import Fenir

/// What a person changes of their own in Settings, as it goes to Fenir.
@MainActor struct AccountTests {
    private let busy = Busy()

    @Test(.shows("profile.everywhere")) func whatSomeoneElseWroteIsNotLost() async throws {
        let feed = await BesidesTests.feed(busy), account = try #require(feed.household.account)
        defer { feed.live.end(forget: true) }
        let now = try await account.about()
        await #expect(throws: Refused.self) { try await account.saveAbout("Call me Anna.", was: now) }
        let sent = try #require(busy.did.last { $0.hasPrefix("PUT /v1/profile") }?.dropFirst("PUT /v1/profile ".count))
        #expect(try JSONDecoder().decode([String: String].self, from: Data(sent.utf8)) == ["text": "Call me Anna.", "was": now])
    }

    @Test(.shows("account.end-session")) func anotherDeviceIsSignedOutFromHere() async throws {
        let feed = await BesidesTests.feed(busy), account = try #require(feed.household.account)
        defer { feed.live.end(forget: true) }
        #expect(try await account.devices().map(\.id) == ["s", "d", "e"])
        try await account.signOut("d")
        // It went by itself before.
        try await account.signOut("nobody")
        #expect(busy.did.map { $0.trimmingCharacters(in: .whitespaces) } == ["DELETE /v1/devices/d", "DELETE /v1/devices/nobody"])
    }

    /// The link that is made here is one that the sign-in on another phone understands.
    @Test(.shows("account.sign-in")) func aLinkLeadsToTheInvitation() async throws {
        let feed = await BesidesTests.feed(busy), account = try #require(feed.household.account)
        defer { feed.live.end(forget: true) }
        let made = try await account.invite("Cleo", as: "guest"), link = try #require(account.link(made.code))
        let read = try Address(link.absoluteString)
        #expect(read.code == "abc-1" && read.places.first?.host() == feed.household.address)
    }

    /// This phone found its Fenir at home, and who is invited may be anywhere.
    @Test(.shows("account.sign-in")) func anInvitationLeadsThereFromElsewhere() async throws {
        let feed = await BesidesTests.feed(busy), key = String(repeating: "ab", count: 32), named = try #require(AppLink(key: key, at: ["192.168.1.20:8420"], name: "homeserver").place)
        // A typed address at home stays in what the phone knows.
        let typed = try #require(AppLink(key: key, at: ["192.168.1.20:8420"], address: "http://192.168.1.20:8420").place)
        defer { feed.live.end(forget: true) }
        func link(_ relay: String?, _ address: String?, from home: URL) throws -> URL {
            let learned = Learned(Wire.Away(key: key, relay: relay, address: address, at: ["192.168.1.20:8420", "192.168.1.21:8420"]), for: home)
            return try #require(AccountSource(live: feed.live, home: home) { learned }.link("abc-1"))
        }
        for home in [named, typed] {
            let anywhere = try link("https://relay.example.com", "https://fenir.example.com", from: home)
            #expect(anywhere.absoluteString == "https://fenir.example.com/join#abc-1", "it opens in a browser too")
            let app = try #require(try link("https://relay.example.com", nil, from: home).link)
            #expect(app.key == key && app.code == "abc-1" && app.relay == "https://relay.example.com" && app.at == ["192.168.1.20:8420", "192.168.1.21:8420"] && app.name == nil)
        }
        #expect(try link(nil, nil, from: typed).absoluteString == "http://192.168.1.20:8420/join#abc-1", "nothing leads there from elsewhere")
        #expect(try link(nil, nil, from: named).link?.code == "abc-1")
    }
}

/// What is known of tokens, what is estimated and what nobody knows are never added to each other.
struct SpentTests {
    private func spent(_ day: String = "2027-01-01", input: Int = 0, output: Int = 0, cached: Int? = nil, told: Int? = nil, estimated: Int = 0, unknown: Int = 0) -> Wire.Spent {
        Wire.Spent(day: day, account: "a", purpose: "chat", totals: .init(final: .init(input: input, output: output, cached: cached), estimated: .init(input: estimated), unknown: .init(requests: unknown, input: 50)),
                   made: told.map { .init(parts: ["chat": 10], split: input, told: $0, thought: 1) })
    }

    @Test(.shows("tokens.every-request")) func eachKindStaysApart() {
        let sum = Took([spent(input: 100, output: 20, cached: 40, told: 100), spent(estimated: 7), spent(unknown: 2)])
        #expect(sum.counted == 120 && sum.estimated == 7 && sum.unknown == 2 && sum.reused == 40 && sum.parts == ["chat": 10])
    }

    @Test(.shows("tokens.where-they-went")) func reuseIsOnlySaidAsFarAsItIsKnown() {
        #expect(Took([spent(input: 100, cached: 40, told: 100)]).reuse == .share(0.4))
        #expect(Took([spent(input: 100, cached: 0, told: 100)]).reuse == Took.Reuse.none)
        #expect(Took([spent(input: 100)]).reuse == .notKnown)
        #expect(Took([spent(input: 100, cached: 40, told: 50)]).reuse == .atLeast(0.4))
        // Before Fenir kept what a request was made of.
        #expect(Took([spent(input: 1000, cached: 1)]).reuse == .some)
    }

    /// Whatever calendar the phone shows, and across a night when the clocks change.
    @Test func theDaysAreThoseOfTheServer() throws {
        var calendar = Calendar(identifier: .buddhist)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let now = try Date("2027-03-29T00:30:00+02:00", strategy: .iso8601)
        let days = DayOfUse.last(3, of: [spent("2027-03-28", input: 5), spent("2027-03-29", input: 7), spent("2027-03-01", input: 9)], now: now, calendar: calendar)
        #expect(days.map(\.id) == ["2027-03-27", "2027-03-28", "2027-03-29"] && days.map(\.sum.counted) == [0, 5, 7])
    }
}
