import Foundation
import Testing
@testable import Fenir

/// A server with a bot, a reminder that came and one that the bot would like to set, a scheduled task, and what came of it.
final class Plans: Way, @unchecked Sendable {
    private let lock = NSLock()
    private var _did: [String] = [], _all: [String: [String: Any]] = [:], _isBroken = false, _lost = 0, _read = 0, _own: Any = "America/New_York", _here: Any = NSNull()
    /// What was asked for that changes something, with what was sent.
    var did: [String] { lock.withLock { _did } }
    var isBroken: Bool { get { lock.withLock { _isBroken } } set { lock.withLock { _isBroken = newValue } } }
    /// How many of the next changes get there while their answer is lost.
    var lost: Int { get { lock.withLock { _lost } } set { lock.withLock { _lost = newValue } } }
    var own: Any { get { lock.withLock { _own } } set { lock.withLock { _own = newValue } } }
    var ids: [String] { lock.withLock { Array(_all.keys) } }
    private var _off: Set<String> = [], _slow: Set<String> = [], _no = 503, _putOff: Int?
    var putOff: Int? { lock.withLock { _putOff } }
    /// What the server can't give now.
    var off: Set<String> { get { lock.withLock { _off } } set { lock.withLock { _off = newValue } } }
    /// And how it says so.
    var no: Int { get { lock.withLock { _no } } set { lock.withLock { _no = newValue } } }
    /// What gets no answer until it is taken out of here.
    var slow: Set<String> { get { lock.withLock { _slow } } set { lock.withLock { _slow = newValue } } }
    func elsewhere(_ id: String, _ what: [String: Any]) { lock.withLock { _all[id] = _all[id]!.merging(what) { $1 }.merging(["version": _all[id]!["version"] as! Int + 1]) { $1 } } }
    var here: Any { get { lock.withLock { _here } } set { lock.withLock { _here = newValue } } }
    func all(_ id: String) -> [String: Any]? { lock.withLock { _all[id] } }

    static let came = Int(Date.now.timeIntervalSince1970 * 1000) - 60_000

    init() {
        _all["daily"] = Self.schedule("daily", "Water the tomatoes", at: "2026-01-06T09:00", next: Self.came + 7_200_000, ["repeat": ["unit": "day", "every": 1], "zone": "America/New_York", "own": true, "new": "only a newer Fenir knows this"])
        _all["wish"] = Self.schedule("wish", "Call the dentist", at: "2026-01-07T15:00", next: nil, ["state": "proposed"])
        _all["came"] = Self.schedule("came", "Take the bread out", at: "2026-01-05T09:30", next: nil, ["state": "over"])
        _all["job"] = Self.schedule("job", "Look at the weather.", at: "2026-01-05T07:00", next: Self.came + 3_600_000, ["repeat": ["unit": "day", "every": 1], "job": ["title": "Morning weather", "to": "inbox", "act": NSNull(), "tell": "always", "model": ["account": "a", "model": "m", "effort": "low"]]])
    }

    static func schedule(_ id: String, _ words: String, at: String, next: Int?, _ more: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "bot": "b", "chat": "c", "words": words, "at": at, "zone": "UTC", "own": false, "repeat": NSNull(), "missed": "once", "job": NSNull(), "state": "on", "version": 1, "next": next ?? NSNull(), "undo": false, "wants": NSNull(), "last": NSNull()].merging(more) { $1 }
    }
    private static func run(_ id: String, _ title: String, n: Int, read: Int, at: Int, state: String = "done") -> [String: Any] {
        ["id": id, "bot": "b", "kind": "task", "n": n, "title": title, "created": at, "active": at, "doing": "nothing", "read": read, "answered": at, "task": ["from": "c", "goal": "Look at the weather.", "state": state, "used": 900, "schedule": "job"]]
    }
    private static func arrived(_ chat: [String: Any], _ said: String) -> [String: Any] { ["schedule": "job", "due": came, "chat": chat, "said": said] }

    func listen(_: String, headers _: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            if isBroken { return into.finish(throwing: URLError(.notConnectedToInternet)) }
            into.yield(.began(status: 200, type: "text/event-stream"))
            into.yield(.bytes(Data("id: p1\ndata: {\"kind\":\"start\"}\n\n".utf8)))
        }
    }

    func ask(_ method: String, _ path: String, headers _: [String: String], body: Data?, within _: TimeInterval) async throws -> Heard {
        if isBroken { throw URLError(.notConnectedToInternet) }
        let sent = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        while slow.contains(path) { try await Task.sleep(for: .milliseconds(5)) }
        if off.contains(path) { return try says(["error": "Not now."], no) }
        let heard = try answer(method, path, sent)
        guard method != "GET" else { return heard }
        return try lock.withLock {
            _did.append("\(method) \(path) \(sent.keys.sorted().joined(separator: ","))".trimmingCharacters(in: .whitespaces))
            if _lost > 0 {
                _lost -= 1
                throw URLError(.timedOut)
            }
            return heard
        }
    }

    private func says(_ what: [String: Any], _ status: Int = 200) throws -> Heard { Heard(status: status, body: try JSONSerialization.data(withJSONObject: what)) }

    private func answer(_ method: String, _ path: String, _ sent: [String: Any]) throws -> Heard {
        let parts = path.split(separator: "/").map(String.init)
        switch (method, path) {
        case ("GET", "/v1/bots"): return try says(["bots": [["id": "b", "n": 1, "name": "Kiko", "chat": "c", "created": 1, "model": ["account": "a", "model": "m"]]]])
        case ("GET", "/v1/chats"): return try says(["chats": [["id": "c", "bot": "b", "kind": "bot-chat", "n": 2, "title": "", "created": 1, "active": 9, "doing": "nothing"]]])
        case ("GET", "/v1/chats/c/messages"):
            return try says(["messages": [
                ["id": "m1", "chat": "c", "n": 3, "created": Self.came - 5000, "text": "I can remind you of it.", "from": "model", "state": "done", "did": [["kind": "schedule", "schedule": all("wish")!]]],
                ["id": "m2", "chat": "c", "n": 4, "created": Self.came, "text": "Take the bread out", "from": "fenir", "card": ["kind": "reminder", "schedule": "came", "due": Self.came, "zone": "UTC", "more": 0, "done": NSNull(), "again": false]],
            ]])
        case ("GET", "/v1/schedules"):
            let (all, own, here) = lock.withLock { (_all.values.filter { ["on", "paused", "proposed"].contains($0["state"] as! String) }.sorted { ($0["next"] as? Int ?? .max) < ($1["next"] as? Int ?? .max) }, _own, _here) }
            return try says(["schedules": all, "zone": ["own": own, "here": here], "fails": 3])
        case ("GET", "/v1/inbox"):
            return try says(["next": "0_1", "runs": [Self.arrived(Self.run("r2", "Morning weather", n: 8, read: 0, at: Self.came), "It stays **dry** until Thursday."), Self.arrived(Self.run("r1", "Morning weather", n: 6, read: Self.came, at: Self.came - 86_400_000, state: "failed"), "")]])
        case ("GET", "/v1/inbox?before=0_1"): return try says(["next": NSNull(), "runs": [Self.arrived(Self.run("r1", "Morning weather", n: 6, read: Self.came, at: Self.came - 86_400_000, state: "failed"), ""), Self.arrived(Self.run("r0", "Morning weather", n: 5, read: Self.came, at: Self.came - 172_800_000), "Rain.")]])
        case ("GET", "/v1/chats/r2/messages"): return try says(["messages": [["id": "x", "chat": "r2", "n": 8, "created": Self.came, "text": "It stays dry until Thursday.", "from": "model", "state": "done"]]])
        case ("GET", "/v1/schedules/job"):
            func coming(_ due: Int, _ run: [String: Any]?, state: String = "came") -> [String: Any] { ["due": due, "state": state, "more": 0, "done": NSNull(), "run": run ?? NSNull()] }
            func run(_ task: Any, _ how: Any, tried: Bool = false) -> [String: Any] { ["task": task, "to": "inbox", "inbox": true, "delivered": NSNull(), "acted": NSNull(), "how": how, "used": 900, "old": false, "tried": tried] }
            return try says(["schedule": all("job")!, "used": 12_400, "comings": [coming(Self.came, run("r2", "done", tried: true)), coming(Self.came - 86_400_000, run("r1", "failed")), coming(Self.came - 172_800_000, run(NSNull(), "done")), coming(Self.came - 259_200_000, nil, state: "skipped")]])
        case ("PUT", "/v1/zone"):
            lock.withLock { if let zone = sent["zone"] { _own = zone }; _here = NSNull() }
            return try says(["zone": ["own": own, "here": NSNull()]])
        case ("PUT", "/v1/schedules/fails"): return try says(["fails": sent["fails"] ?? NSNull()])
        case ("POST", "/v1/schedules"):
            let id = sent["id"] as! String
            lock.withLock { if _all[id] == nil { _all[id] = Self.schedule(id, sent["words"] as! String, at: sent["at"] as! String, next: Self.came + 600_000, sent.filter { $0.key == "repeat" || $0.key == "job" || ($0.key == "zone" && !($0.value is NSNull)) }) } }
            return try says(["schedule": all(id)!])
        case (_, _) where parts.count >= 3 && parts[1] == "schedules":
            guard var it = all(parts[2]) else { return try says(["error": "Not there."], 404) }
            if let version = sent["version"] as? Int, version != it["version"] as? Int { return try says(["error": "It was changed meanwhile."], 409) }
            switch (method, parts.dropFirst(3).first) {
            case ("PATCH", _): it.merge(sent.filter { $0.key != "version" }) { $1 }
            case (_, "answer"): it["state"] = sent["answer"] as? String == "done" ? "on" : "declined"
            case (_, "put-off"): lock.withLock { _putOff = sent["at"] as? Int }
            case (_, "turn"):
                switch sent["what"] as? String {
                case "cancel": (it["state"], it["next"]) = ("canceled", NSNull())
                case "pause": (it["state"], it["next"]) = ("paused", NSNull())
                case "resume": (it["state"], it["next"]) = ("on", Self.came + 7_200_000)
                default: break
                }
            default: break
            }
            it["version"] = (it["version"] as! Int) + 1
            lock.withLock { _all[parts[2]] = it }
            return try says(["schedule": it])
        case ("GET", _) where path.hasSuffix("/messages"): return try says(["messages": []])
        case ("GET", _): return try says(["error": "Not there."], 404)
        default: return try says([:])
        }
    }
}

@MainActor struct PlanTests {
    private let plans = Plans()
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    static func feed(_ plans: Plans, in folder: URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), person: String = "ana") -> Feed {
        let live = Live(me: Wire.Me(person: person, name: "Ana", role: "owner", session: "s"), asker: Asker(way: plans, secret: "x"), saves: Saves(person: person, in: folder))
        let feed = Feed(live: live, address: URL(string: "http://fenir.local")!)
        live.begin()
        return feed
    }
    private func begun() async throws -> (Feed, Schedules) {
        let feed = Self.feed(plans, in: folder), schedules = try #require(feed.household.schedules)
        await until("they are there") { schedules.all != nil && schedules.came.count == 2 && feed.household.conversations.first?.messages.count == 3 }
        return (feed, schedules)
    }
    private func planning(_ feed: Feed) -> Planning? { feed.household.conversations.first?.messages.lazy.compactMap { if case .planning(let it) = $0.kind { it } else { nil } }.first }
    private func reminder(_ feed: Feed) -> Reminder? { feed.household.conversations.first?.messages.lazy.compactMap { if case .reminder(let it) = $0.kind { it } else { nil } }.first }

    // MARK: What a real Fenir says

    @Test(.shows("remind.on-time")) func aReminderThatCameIsReadAsFenirSaysIt() throws {
        let state = try #require(Recorded.all["reminders"]).play(), known = { var known = Known(); known.state = state; return known }()
        let came = Talk.messages(of: "chat-1", in: known).compactMap { if case .reminder(let it) = $0.kind { it } else { nil } }
        #expect(came.map(\.words) == ["Take the bread out"] && came.first?.isDone == true && came.first?.schedule == "schedule-3")
        let set = Talk.messages(of: "chat-2", in: known).compactMap { if case .planning(let it) = $0.kind { it.schedule } else { nil } }
        #expect(set.map(\.words) == ["Water the tomatoes", "Call the dentist"] && set.map(\.state) == ["on", "canceled"])
        #expect(set.first?.repeat?.inWords == "Every day" && set.first?.when.contains("New York time") == true)
    }

    @Test func allThatFenirSaysOfThemIsRead() throws {
        for name in ["reminders", "scheduled"] {
            let steps = try #require(Recorded.all[name]).steps
            #expect(steps.contains { $0.schedules?.schedules.isEmpty == false }, "\(name)")
        }
        let steps = try #require(Recorded.all["scheduled"]).steps
        #expect(steps.compactMap(\.inbox).last?.runs.first?.chat.title == "Kettle prices")
        #expect(steps.compactMap(\.schedule).first?.comings.first?.run?.how == "done")
    }

    // MARK: In a chat

    @Test(.shows("remind.consent")) func aWishCountsOnlyWhenThePersonAgreesToWhatTheySaw() async throws {
        let (feed, schedules) = try await begun(), talk = feed.household.conversations[0]
        defer { feed.live.end(forget: true) }
        #expect(planning(feed)?.schedule.asks == true && schedules.asks.map(\.id) == ["wish"] && plans.did == [])
        talk.plan("m1/wish", .agree(true))
        #expect(planning(feed)?.isSaying == true && planning(feed)?.schedule.asks == true, "nothing claims to be done before it is")
        talk.plan("m1/wish", .agree(true)) // a second tap
        await until("it counts") { planning(feed)?.schedule.state == "on" }
        #expect(plans.did == ["POST /v1/schedules/wish/answer answer,version"] && schedules.asks.isEmpty)
    }

    @Test(.shows("remind.consent")) func aYesToSomethingNewerIsRefused() async throws {
        let (feed, _) = try await begun(), talk = feed.household.conversations[0]
        defer { feed.live.end(forget: true) }
        _ = try await plans.ask("POST", "/v1/schedules/wish/other", headers: [:], body: nil, within: 1) // the bot changed its mind
        talk.plan("m1/wish", .agree(true))
        await until("it says why") { planning(feed)?.problem == "It was changed meanwhile." }
        #expect(plans.all("wish")?["state"] as? String == "proposed")
    }

    @Test(.shows("remind.on-time")) func aReminderIsDoneOrComesAgain() async throws {
        let (feed, _) = try await begun(), talk = feed.household.conversations[0]
        defer { feed.live.end(forget: true) }
        #expect(reminder(feed)?.words == "Take the bread out" && reminder(feed)?.late == nil && reminder(feed)?.isFresh == true)
        plans.isBroken = true
        talk.plan("m2", .done)
        await until("it says so") { reminder(feed)?.problem != nil }
        #expect(reminder(feed)?.isDone == false)
        plans.isBroken = false
        talk.plan("m2", .later(.hour))
        await until("it comes again") { reminder(feed)?.again != nil }
        #expect(reminder(feed)?.problem == nil)
        talk.plan("m2", .done)
        await until("it is done") { reminder(feed)?.isDone == true }
        #expect(plans.did == ["POST /v1/schedules/came/put-off at", "POST /v1/schedules/came/done due"])
    }

    /// Nobody agrees to another model without reading it.
    @Test(.shows("remind.consent")) func aWishSaysWithWhichModel() throws {
        func job(_ model: ModelChoice?) -> Wire.Errand { Wire.Errand(title: "Weather", to: "inbox", act: nil, tell: "always", model: model) }
        let models = try JSONDecoder().decode(Wire.Models.self, from: Data(#"{"models":[{"ref":{"account":"a","model":"big-1"},"name":"Big","accountName":"Home key","efforts":["low","high"]}],"problems":[],"loading":[],"pins":[]}"#.utf8))
        let usual = job(nil), other = job(ModelChoice(account: "a", model: "big-1", effort: "high", fast: true))
        #expect(usual.doer("Kiko", models) == nil && usual.doer("Kiko", models, always: true) == "The model that Kiko uses does it.")
        #expect(other.doer("Kiko", models) == "Big does it, on Home key. How much it thinks: High. It is set to faster answers.")
        #expect(other.doer("Kiko", nil)?.hasPrefix("big-1 does it, on the account a.") == true, "also before the models are there")
        var wish = try JSONDecoder().decode(Wire.Schedule.self, from: JSONSerialization.data(withJSONObject: Plans().all("job")!))
        wish.job?.model = nil
        var set = wish.planned
        set.job?.model = other.model
        wish.wants = Wire.Schedule.Wish(what: "change", set: set)
        let card = Planning(schedule: wish, models: models, bot: "Kiko")
        #expect(card.doer == "The model that Kiko uses does it." && card.doerThen?.hasPrefix("Big does it") == true)
    }

    @Test(.shows("remind.on-time")) func puttingItOffAgainAfterALostAnswerAsksForTheSameTime() async throws {
        let (feed, _) = try await begun(), talk = feed.household.conversations[0]
        defer { feed.live.end(forget: true) }
        plans.lost = 1
        talk.plan("m2", .later(.minutes))
        await until("it says so") { reminder(feed)?.problem != nil }
        let first = plans.putOff
        try #require(talk.talk as? Talk).clock = { .now + 180 }
        talk.plan("m2", .later(.minutes))
        await until("it comes again") { reminder(feed)?.again != nil }
        #expect(first != nil && plans.putOff == first)
        #expect(reminder(feed)?.again.map { Int($0.timeIntervalSince1970 * 1000) } == first)
    }

    /// Days and times in an overview are those of this phone, so tomorrow there never stands above today here.
    @Test func overviewsGoByThisPhonesClock() async throws {
        let feed = Self.feed(Plans()), schedules = try #require(feed.household.schedules)
        defer { feed.live.end(forget: true) }
        await until("they are there") { schedules.all != nil && feed.household.conversations.first != nil }
        #expect(feed.household.needing.count == 1, "a wish needs the person too")
        var soon = try #require(schedules.all?.schedules.first { $0.id == "job" }), later = soon
        let here = try #require(TimeZone(identifier: "America/New_York")), now = try #require(PlanTime.clock("2027-01-01T23:10")) // 6:10 PM there
        (soon.next, soon.zone, later.id, later.zone) = (Int(now.timeIntervalSince1970 + 3300) * 1000, "UTC", "later", "America/New_York")
        later.next = soon.next! + 3_600_000
        #expect(ComingUp.days([soon, later], now: now, here: here).map(\.some.count) == [2])
        let next = ComingUp.next([soon, later], now: now, here: here)
        #expect(next.map { $0.day != nil } == [true, false] && next.first?.when == PlanTime.time(soon.nextDate!, in: here))
        #expect(PlanTime.isElsewhere("UTC", at: now, here: here) && !PlanTime.isElsewhere("America/Toronto", at: now, here: here))
    }

    @Test(.shows("remind.zone")) func oneThatCameLateSaysWhenItWasMeant() {
        var known = Known()
        func came(_ more: Int, again: Bool = false) -> String? {
            known.state = ServerState()
            known.state.apply(.message(Wire.Message(id: "m", chat: "c", n: 1, created: 1_767_700_000_000, text: "Call", from: .fenir, card: Wire.Card(kind: "reminder", due: 1_767_605_400_000, zone: "Europe/Lisbon", again: again, schedule: "s", more: more))))
            guard case .reminder(let it)? = Talk.messages(of: "c", in: known, now: 1_767_700_000_000).first?.kind else { return "no reminder" }
            return it.late
        }
        #expect(came(0)?.contains("Lisbon time, but Fenir was off.") == true && came(0)?.contains("9:30") == true)
        #expect(came(3)?.hasSuffix("3 times before it were left out.") == true)
        #expect(came(0, again: true) == nil, "the person put it off")
    }

    // MARK: Setting and changing

    private func plan(_ words: String, every: Wire.Repeat? = nil) -> Wire.Planned { Wire.Planned(words: words, at: "2027-01-08T15:00", zone: nil, repeat: every, missed: "once", job: nil) }

    /// Whether it is there is found out first, with exactly what was sent. A change elsewhere meanwhile stays.
    @Test(.shows("remind.change")) func aLostAnswerNeverSetsItTwice() async throws {
        let (feed, schedules) = try await begun()
        defer { feed.live.end(forget: true) }
        var setting = Schedules.Setting()
        plans.lost = 1
        await #expect(throws: NoAnswer.self) { try await schedules.set(plan("Call Ben"), with: "c", &setting) }
        #expect(setting.mayBeThere)
        let id = try #require(plans.ids.first { !["daily", "wish", "came", "job"].contains($0) })
        plans.elsewhere(id, ["at": "2027-01-09T10:00"])
        plans.off = ["/v1/schedules"]
        await #expect(throws: Refused.self) { try await schedules.set(plan("Call Ben"), with: "c", &setting) }
        #expect(setting.mayBeThere, "a server that can't answer now doesn't say that it isn't there")
        for no in [429, 404, 403] {
            plans.no = no
            await #expect(throws: Refused.self) { try await schedules.set(plan("Something else"), with: "c", &setting) }
            #expect(setting.mayBeThere, "and neither does one that was asked too much, or something on the way: \(no)")
        }
        plans.off = []
        let one = try await schedules.set(plan("Something else"), with: "c", &setting)
        #expect(one.id == id && one.words == "Call Ben" && one.at == "2027-01-09T10:00" && !setting.mayBeThere)
        #expect(plans.ids.count == 5 && !plans.did.contains { $0.hasPrefix("PATCH") })
        #expect(one.zone == TimeZone.current.identifier, "what comes once is meant for where the person is")
    }

    /// Who leaves the form before it is known goes on with the same one.
    @Test(.shows("remind.change")) func leavingBeforeTheAnswerNeverSetsItTwice() async throws {
        let (feed, schedules) = try await begun()
        defer { feed.live.end(forget: true) }
        var first = Schedules.Setting()
        plans.lost = 1
        await #expect(throws: NoAnswer.self) { try await schedules.set(plan("Call Ben"), with: "c", &first) }
        let left = try #require(schedules.unsure[false])
        #expect(left.plan == plan("Call Ben") && left.bot == "c" && left.setting.mayBeThere && schedules.unsure[true] == nil)
        var again = left.setting
        try await schedules.set(left.plan, with: left.bot, &again)
        #expect(plans.ids.count == 5 && schedules.unsure.isEmpty && !again.mayBeThere)

        // Also while something else is asked for first.
        plans.own = NSNull()
        schedules.refresh()
        await until("no time zone is theirs") { schedules.all?.zone.own == nil }
        plans.slow = ["/v1/zone"]
        let daily = plan("Water the herbs", every: .init(unit: "day", every: 1))
        let sent = Task { var setting = Schedules.Setting(); try await schedules.set(daily, with: "c", &setting) }
        await until("it is on its way") { schedules.unsure[false] != nil }
        let early = try #require(schedules.unsure[false])
        #expect(early.plan == daily && early.setting.mayBeThere)
        var same = early.setting
        plans.slow = []
        try await sent.value
        try await schedules.set(early.plan, with: early.bot, &same)
        #expect(plans.ids.count == 6 && schedules.unsure.isEmpty)
        // The first can't set the time zone, while the second already sent it and hears nothing.
        plans.own = NSNull()
        schedules.refresh()
        await until("no time zone is theirs") { schedules.all?.zone.own == nil }
        plans.slow = ["/v1/zone"]
        let held = Task { var setting = Schedules.Setting(); try await schedules.set(daily, with: "c", &setting) }
        await until("it is on its way") { schedules.unsure[false] != nil }
        var twin = try #require(schedules.unsure[false]).setting
        plans.own = "America/New_York"
        schedules.refresh()
        await until("another device set it") { schedules.all?.zone.own != nil }
        plans.lost = 1
        await #expect(throws: NoAnswer.self) { try await schedules.set(daily, with: "c", &twin) }
        plans.off = ["/v1/zone"]
        plans.slow = []
        await #expect(throws: Refused.self) { try await held.value }
        var last = try #require(schedules.unsure[false]).setting
        plans.off = []
        try await schedules.set(daily, with: "c", &last)
        #expect(plans.ids.count == 7 && schedules.unsure.isEmpty)
        plans.off = ["/v1/schedules"]
        plans.no = 409
        var refused = Schedules.Setting()
        await #expect(throws: Refused.self) { try await schedules.set(plan("Call Ana"), with: "c", &refused) }
        #expect(schedules.unsure.isEmpty, "a no is an answer")
    }

    /// One of the two lists shows also while the other can't be had, and asking twice for older ones has each once.
    @Test func oneListDoesntHoldUpTheOther() async throws {
        plans.off = ["/v1/inbox"]
        let feed = Self.feed(plans), schedules = try #require(feed.household.schedules)
        defer { feed.live.end(forget: true) }
        await until("those that come are there") { schedules.all != nil && schedules.problem != nil }
        #expect(schedules.inbox == nil)
        plans.off = []
        await until("Inbox is there") { schedules.came.count == 2 }
        async let first: Void = schedules.more()
        async let second: Void = schedules.more()
        _ = try await (first, second)
        #expect(schedules.came.map(\.id) == ["r2", "r1", "r0"])
    }

    @Test(.shows("remind.change")) func onlyWhatChangedIsSentAndNothingOlderComesBack() async throws {
        let (feed, schedules) = try await begun()
        defer { feed.live.end(forget: true) }
        let daily = try #require(schedules.all?.schedules.first { $0.id == "daily" })
        var new = daily.planned
        new.at = "2026-01-06T08:00"
        try await schedules.change(daily, to: new)
        #expect(plans.did.last == "PATCH /v1/schedules/daily at,version")
        // The form was open while it changed elsewhere.
        await #expect(throws: Refused.self) { try await schedules.change(daily, to: plan("Something else")) }
        #expect(plans.all("daily")?["words"] as? String == "Water the tomatoes")
        func now() -> Wire.Schedule? { schedules.all?.schedules.first { $0.id == "daily" } }
        try await schedules.turn(try #require(now()), .pause)
        #expect(now()?.state == "paused" && now()?.next == nil)
        try await schedules.turn(try #require(now()), .resume)
        #expect(now()?.state == "on")
        try await schedules.turn(try #require(now()), .cancel)
        #expect(now() == nil)
        await until("the list came again") { schedules.all?.schedules.map(\.id) == ["job", "wish"] }
    }

    @Test(.shows("remind.zone")) func whatRepeatsGoesByThePersonsOwnTime() async throws {
        plans.here = "Europe/Lisbon"
        let (feed, schedules) = try await begun()
        defer { feed.live.end(forget: true) }
        #expect(schedules.all?.zone == Wire.Zones(own: "America/New_York", here: "Europe/Lisbon"), "it is asked, and nothing moved")
        try await schedules.use(zone: nil)
        #expect(schedules.all?.zone == Wire.Zones(own: "America/New_York", here: nil))
        var setting = Schedules.Setting()
        plans.own = NSNull()
        schedules.refresh()
        await until("nobody has said") { schedules.all?.zone.own == nil }
        try await schedules.set(plan("Call Ben", every: .init(unit: "week", every: 1)), with: "c", &setting)
        #expect(plans.did.suffix(2) == ["PUT /v1/zone zone", "POST /v1/schedules at,bot,id,job,missed,repeat,words,zone"])
    }

    // MARK: Scheduled tasks and Inbox

    @Test(.shows("schedule.run")) func whatCameOfAScheduledTaskIsInInbox() async throws {
        let (feed, schedules) = try await begun(), model = AppModel(household: feed.household), stage = FakeStage()
        defer { feed.live.end(forget: true) }
        (stage.model, model.stage) = (model, stage)
        #expect(schedules.came.map(\.id) == ["r2", "r1"] && schedules.came.map(\.isNew) == [true, false] && schedules.unread == 1)
        #expect(schedules.came[0].said == "It stays dry until Thursday." && schedules.came[1].it.state == .failed)
        try await schedules.more()
        #expect(schedules.came.map(\.id) == ["r2", "r1", "r0"] && !schedules.hasOlder)
        // It is a conversation to go on with, and opening it reads it.
        model.openTapped("r2")
        #expect(model.current == "r2")
        await until("it is read") { schedules.unread == 0 }
        await until("their other devices hear of it") { plans.did.contains { $0.hasPrefix("PUT /v1/chats/r2/read") } }
    }

    @Test(.shows("schedule.run")) func oneCanBeDoneAtOnceAndGivesUpWhenThePersonWants() async throws {
        let (feed, schedules) = try await begun()
        defer { feed.live.end(forget: true) }
        let job = try #require(schedules.all?.schedules.first { $0.id == "job" })
        try await schedules.turn(job, .tryNow)
        #expect(plans.did.last == "POST /v1/schedules/job/turn version,what")
        try await schedules.pause(after: nil)
        #expect(plans.did.last == "PUT /v1/schedules/fails fails")
        let whole = try await schedules.whole("job")
        #expect(whole.comings.map { $0.outcome(nil) } == ["You tried it. It is done. About 900 tokens.", "It didn’t get to the end. About 900 tokens.", "It is done. It was deleted.", "Left out, since Fenir was off."])
    }

    @Test(.shows("schedule.act")) func onlyThePersonHasABotActOnIt() async throws {
        let (feed, schedules) = try await begun()
        defer { feed.live.end(forget: true) }
        let job = try #require(schedules.all?.schedules.first { $0.id == "job" })
        #expect(job.job?.goes("Kiko") == ["What comes of it goes to Inbox.", "Nothing else happens with it."])
        var plan = job.planned
        plan.job?.act = "Move the picnic."
        let now = try await schedules.change(job, to: plan)
        #expect(plans.did.last == "PATCH /v1/schedules/job job,version" && now.job?.act == "Move the picnic." && now.job?.model == job.job?.model)
        #expect(now.job?.goes("Kiko").contains("Then Kiko acts on it: Move the picnic.") == true)
    }

    // MARK: On this phone

    @Test(.shows("remind.zone")) func theyShowWithoutAConnectionAndOnlyToTheirOwner() async throws {
        let (feed, schedules) = try await begun(), was = schedules.all
        feed.live.saveAndWait()
        feed.live.end(forget: false)
        plans.isBroken = true
        let again = Self.feed(plans, in: folder), shown = try #require(again.household.schedules)
        #expect(shown.all == was && shown.came.map(\.id) == ["r2", "r1"])
        // Somebody else signs in on this phone.
        let ben = Self.feed(plans, in: folder, person: "ben"), theirs = try #require(ben.household.schedules)
        #expect(theirs.all == nil && theirs.came.isEmpty && theirs.inbox == nil)
        ben.live.end(forget: true)
        // And nothing of it is left when Ana signs out.
        again.live.end(forget: true)
        let after = Self.feed(plans, in: folder), left = try #require(after.household.schedules)
        #expect(left.all == nil && left.came.isEmpty)
        after.live.end(forget: true)
    }

    // MARK: Words

    @Test func howOftenInWords() {
        func said(_ unit: String, _ every: Int = 1, _ days: [Int]? = nil, nth: Int? = nil, until: String? = nil) -> String { Wire.Repeat(unit: unit, every: every, days: days, nth: nth, until: until).inWords }
        #expect(said("minute", 60) == "Every hour" && said("day") == "Every day" && said("week", 1, [1, 2, 3, 4, 5]) == "Every weekday")
        #expect(said("week", 1, [7]) == "Every week on Sunday" && said("week", 1, [1, 5]) == "Every week on Monday and Friday")
        #expect(said("month", 1, [1], nth: -1) == "Every month on the last Monday" && said("month", 1, [3], nth: 2) == "Every month on the second Wednesday")
        #expect(said("fortnight") == "It comes again and again", "a newer Fenir may know others")
        #expect(Wire.Repeat(unit: "day", every: 1, until: "2027-01-08").ends?.contains("January") == true)
    }

    @Test(.shows("remind.zone")) func timesAreThoseOfTheirPlace() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo")), at = try #require(PlanTime.clock("2027-01-08T15:00")) // 0:00 on January 9 in Tokyo
        #expect(PlanTime.moment(at, in: zone, now: at).contains("Saturday") && PlanTime.day(at, in: zone, now: at) == "Today")
        #expect(PlanTime.day(at, in: zone, now: at.addingTimeInterval(-60)) == "Tomorrow" && PlanTime.day(at, in: .gmt, now: at.addingTimeInterval(-60)) == "Today")
        #expect(PlanTime.written(at) == "2027-01-08T15:00" && PlanTime.name("America/Argentina/Buenos_Aires") == "Buenos Aires time")
        #expect(PlanTime.written(PlanTime.soon(at.addingTimeInterval(1200), in: zone)) == "2027-01-09T01:00")
        #expect(PlanAct.Later.minutes.from(at.addingTimeInterval(1)) == at.addingTimeInterval(660))
    }

    @Test func whatComesMeanwhileDoesntMoveWhatSomeoneLooksAt() {
        #expect(Came.order(["a", "b"], seen: []) == ["a", "b"])
        // b was read, so the server has it further down. n is new, and o came with older ones.
        #expect(Came.order(["n", "c", "a", "b", "o"], seen: ["a", "b", "c"]) == ["n", "a", "b", "c", "o"])
        #expect(Came.order(["c"], seen: ["a", "b", "c"]) == ["c"] && Came.order(["x"], seen: ["a"]) == ["x"])
    }
}
