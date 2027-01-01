import Foundation
import Observation

/// A person's reminders and scheduled tasks, and what came of them. What was there last shows at once, also without a
/// connection. Errors are sentences to show.
@MainActor @Observable final class Schedules {
    /// Those that can still come, the next one first, and those that wait for the person's yes.
    private(set) var all: Wire.Schedules?
    /// What is in Inbox, as far as it was asked for. What nobody has read comes first.
    private(set) var came: [Came] = []
    /// Nil until it was ever asked for.
    private(set) var inbox: Wire.Inbox?
    /// Why they can't be had now.
    private(set) var problem: String?
    /// Counts how often they came, also when the list is the same: a run can be over without that.
    private(set) var loads = 0
    private var older: (runs: [Wire.Arrived], from: String?, next: String?)?
    @ObservationIgnored private let live: Live
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var isWanted = false
    /// Counts what changed here. What was asked for before that is old when it comes.
    @ObservationIgnored private var changes = 0

    var asks: [Wire.Schedule] { all?.schedules.filter(\.asks) ?? [] }
    var unread: Int { came.count(where: \.isNew) }
    /// There are older ones than those in `came`.
    var hasOlder: Bool { next != nil }
    /// Once the first page ends elsewhere, some can be between it and what came after it.
    private var next: String? { if let older, older.from == inbox?.next { older.next } else { inbox?.next } }

    init(live: Live) {
        self.live = live
        all = live.kept("schedules")
        inbox = live.kept("inbox")
        look()
    }

    // MARK: Getting them

    /// Has them come again. What can pass is tried until it works, and with the next connection.
    func refresh() {
        isWanted = true
        guard loading == nil else { return }
        loading = Task { [weak self] in
            var wait = 1
            while let self, self.isWanted {
                self.isWanted = false
                do {
                    try await self.load()
                    self.problem = nil
                    wait = 1
                } catch is CancellationError { break } catch {
                    self.problem = error.inWords
                    if let no = error as? Refused, no.status < 500, no.status != 429 { break }
                    guard self.live.line.on else { break }
                    self.isWanted = true
                    wait = min(wait * 2, 60)
                    try? await Task.sleep(for: .seconds(max(wait, (error as? Refused)?.wait ?? 0)))
                }
            }
            self?.loading = nil
        }
    }

    private func load() async throws {
        let before = changes
        async let some = live.ask(Wire.Schedules.self, "GET", "/v1/schedules")
        async let runs = live.ask(Wire.Inbox.self, "GET", "/v1/inbox")
        // What came of one of them shows also when the other failed.
        var failed: (any Error)?
        do {
            let now = try await some
            if before == changes { show(now) } else { isWanted = true }
        } catch { failed = error }
        do {
            let arrived = try await runs
            if inbox != arrived {
                inbox = arrived
                live.keep(arrived, as: "inbox")
            }
            live.take(arrived.runs.map(\.chat))
            look()
        } catch { failed = failed ?? error }
        loads += 1
        if let failed { throw failed }
    }

    private func show(_ now: Wire.Schedules) {
        guard all != now else { return }
        all = now
        live.keep(now, as: "schedules")
    }

    /// What is in Inbox as it is now: what was read or went on since, here or elsewhere, shows at once.
    func look() {
        let first = inbox?.runs ?? [], has = Set(first.map(\.id))
        let now = (first + (older?.runs.filter { !has.contains($0.id) } ?? [])).compactMap { run -> Came? in
            guard !live.isGone(known: run.id) else { return nil }
            let here = live.known.state.chats[run.id], chat = here.map { $0.n >= run.chat.n ? $0 : run.chat } ?? run.chat
            guard let bot = live.known.state.bots[chat.bot] else { return nil }
            return Came(it: Beside(chat, of: bot.chat), isNew: live.isUnread(chat), said: Written.plain(run.said).trimmingCharacters(in: .whitespacesAndNewlines), at: Date(timeIntervalSince1970: Double(chat.answered ?? chat.created) / 1000))
        }
        if came != now { came = now }
    }

    /// Older ones of Inbox.
    func more() async throws {
        let from = inbox?.next, has = Set(((inbox?.runs ?? []) + (older?.runs ?? [])).map(\.id))
        var before = next, some: [Wire.Arrived] = []
        // One that was read meanwhile is further down, so a page can have nothing new.
        while let at = before, !some.contains(where: { !has.contains($0.id) }) {
            let page = try await live.ask(Wire.Inbox.self, "GET", "/v1/inbox?before=\(at)")
            some += page.runs
            before = page.next
        }
        let there = Set(((inbox?.runs ?? []) + (older?.runs ?? [])).map(\.id)) // they can have been asked for twice
        older = ((older?.runs ?? []) + some.filter { !there.contains($0.id) }, from, before)
        live.take(some.map(\.chat))
        look()
    }

    /// One, with the times that it came.
    func whole(_ id: String) async throws -> Wire.ScheduleAndAll { try await live.ask(Wire.ScheduleAndAll.self, "GET", "/v1/schedules/\(id)") }
    /// How a run stands, if it is known here.
    func run(_ chat: String) -> Beside? {
        guard let it = live.known.state.chats[chat], let bot = live.known.state.bots[it.bot] else { return nil }
        return Beside(it, of: bot.chat)
    }
    func isGone(run chat: String) -> Bool { live.isGone(known: chat) }

    // MARK: What the person does

    /// One that is being set. The ID stays until it worked, so that a lost answer never sets it twice.
    struct Setting {
        fileprivate let id = Live.newID()
        /// What was sent last when no answer came. It may be there.
        fileprivate var sent: [String: JSON]?
        /// How it was when a change was sent and got no answer. Nil while only setting it did.
        fileprivate var seen: Wire.Schedule?
        /// What was changed elsewhere and stays, with what the person had there.
        fileprivate var theirs: [String: JSON] = [:]
        /// Its bot can't be another one any more then.
        var mayBeThere: Bool { sent != nil }
    }

    /// `bot`: its chat. What happens once is meant for where the person is now. What repeats goes by their own time zone.
    @discardableResult func set(_ plan: Wire.Planned, with bot: String, _ setting: inout Setting) async throws -> Wire.Schedule {
        guard let bot = live.known.state.bots.values.first(where: { $0.chat == bot }) else { throw NoAnswer() }
        if plan.repeat != nil, all == nil { show(try await live.ask(Wire.Schedules.self, "GET", "/v1/schedules")) } // theirs may be there already
        if plan.repeat != nil, all?.zone.own == nil { try await use(zone: TimeZone.current.identifier) }
        let body = plan.body.merging(["id": .text(setting.id), "bot": .text(bot.id), "zone": plan.repeat == nil ? .text(TimeZone.current.identifier) : .null]) { $1 }
        let one: Wire.Schedule
        do { one = try await self.one("POST", "", body) } catch let no as NoAnswer {
            setting.sent = setting.sent ?? plan.body
            throw no
        }
        let more = try missing(in: one, of: plan, &setting)
        if more.isEmpty { return one }
        do { return try await change(one, more) } catch let no as NoAnswer {
            (setting.sent, setting.seen) = (plan.body, one)
            throw no
        }
    }

    /// What still has to be changed in one that was there already. What was changed elsewhere stays, unless the person wrote
    /// something else here since. Each change makes the version one higher, and only one change can follow a version.
    private func missing(in one: Wire.Schedule, of plan: Wire.Planned, _ setting: inout Setting) throws -> [String: JSON] {
        guard let sent = setting.sent else { return [:] }
        let now = one.planned.body
        return try plan.body.filter { key, value in
            if now[key] == value || setting.theirs[key] == value { return false }
            if sent[key] != value { return true }
            if let seen = setting.seen, seen.planned.body[key] == now[key] {
                if one.version <= seen.version + 1 { return true } // the one that got no answer wasn't made
                // It may have been, and been changed back since. Only the person can say what it should be.
                refresh()
                throw Refused(status: 409, why: String(localized: "This was changed in the meantime. Look at it again under Coming up."))
            }
            setting.theirs[key] = value
            return false
        }
    }

    /// Only what differs is sent, so that nothing is lost that only a newer Fenir knows.
    @discardableResult func change(_ it: Wire.Schedule, to plan: Wire.Planned) async throws -> Wire.Schedule {
        let was = it.planned.body, body = plan.body.filter { was[$0.key] != $0.value }
        return body.isEmpty ? it : try await change(it, body)
    }
    private func change(_ it: Wire.Schedule, _ body: [String: JSON]) async throws -> Wire.Schedule {
        try await one("PATCH", "/\(it.id)", body.merging(["version": .number(it.version)]) { $1 })
    }

    enum Turn: String, Sendable { case cancel, pause, resume, tryNow = "try" }
    func turn(_ it: Wire.Schedule, _ what: Turn) async throws { try await one("POST", "/\(it.id)/turn", ["what": .text(what.rawValue), "version": .number(it.version)]) }

    /// To what a bot would like to do. `it`: as the person saw it, so that they never agree to something newer.
    @discardableResult func answer(_ it: Wire.Schedule, _ agrees: Bool) async throws -> Wire.Schedule {
        try await one("POST", "/\(it.id)/answer", ["answer": .text(agrees ? "done" : "declined"), "version": .number(it.version)])
    }
    /// Takes back what a bot changed.
    @discardableResult func undo(_ it: Wire.Schedule) async throws -> Wire.Schedule { try await one("POST", "/\(it.id)/undo") }
    /// The person did what it was about. `due`: which time it was.
    func done(_ id: String, due: Int) async throws { try await one("POST", "/\(id)/done", ["due": .number(due)]) }
    func putOff(_ id: String, to at: Date) async throws { try await one("POST", "/\(id)/put-off", ["at": .number(Int(at.timeIntervalSince1970 * 1000))]) }

    /// After how many failures in a row a scheduled task is paused. Nil: never.
    func pause(after fails: Int?) async throws {
        let now = try await live.ask(Wire.Fails.self, "PUT", "/v1/schedules/fails", ["fails": fails.map { JSON.number($0) } ?? .null])
        changes += 1
        if var all {
            all.fails = now.fails
            show(all)
        }
    }

    /// The person's own time zone. Nil: theirs stays, though their device is in another now.
    func use(zone: String?) async throws {
        let now = try await live.ask(Wire.NewZones.self, "PUT", "/v1/zone", zone.map { ["zone": JSON.text($0)] } ?? [:])
        changes += 1
        if var all {
            all.zone = now.zone
            show(all)
        }
        refresh() // what goes by it moved
    }

    @discardableResult private func one(_ method: String, _ path: String, _ body: [String: JSON] = [:]) async throws -> Wire.Schedule {
        do {
            let it = try await live.ask(Wire.OneSchedule.self, method, "/v1/schedules\(path)", body).schedule
            changes += 1
            if var all {
                // Where it belongs, before the server's list comes again.
                all.schedules = (all.schedules.filter { $0.id != it.id } + (it.isStill ? [it] : [])).enumerated().sorted { ($0.element.next ?? .max, $0.offset) < ($1.element.next ?? .max, $1.offset) }.map(\.element)
                show(all)
            }
            return it
        } catch let no as Refused {
            refresh() // it isn't as it was shown
            throw no
        }
    }
}

extension Wire.Planned {
    /// As the server takes it, without the time zone.
    var body: [String: JSON] { ["words": .text(words), "at": .text(at), "repeat": `repeat`?.body ?? .null, "missed": .text(missed), "job": job?.body ?? .null] }
}
extension Wire.Repeat {
    var body: JSON {
        var all: [String: JSON] = ["unit": .text(unit), "every": .number(every)]
        all["days"] = days.map { .numbers($0) }
        all["nth"] = nth.map { .number($0) }
        all["until"] = until.map { .text($0) }
        return .all(all)
    }
}
extension Wire.Errand {
    var body: JSON {
        var choice: [String: JSON]?
        if let model {
            choice = ["account": .text(model.account), "model": .text(model.model)]
            choice?["effort"] = model.effort.map { .text($0) }
            choice?["fast"] = model.fast.map { .yes($0) }
        }
        return .all(["title": .text(title), "to": .text(to), "act": act.map { .text($0) } ?? .null, "tell": .text(tell), "model": choice.map { .all($0) } ?? .null])
    }
}
