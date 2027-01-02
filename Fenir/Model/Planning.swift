import Foundation

/// A reminder or a scheduled task under a bot's answer: what it set, or would like to.
struct Planning: Equatable, Sendable {
    var schedule: Wire.Schedule
    /// With which model it is done, and would be after the change that a bot wishes for.
    var doer: String?
    var doerThen: String?
    /// What the person said about it is on its way.
    var isSaying = false
    var problem: String?

    init(schedule: Wire.Schedule, models: Wire.Models?, bot: String, isSaying: Bool = false, problem: String? = nil) {
        (self.schedule, self.isSaying, self.problem) = (schedule, isSaying, problem)
        // The usual one is only said where it is part of the change.
        let now = schedule.job, then = schedule.wants?.set?.job, differs = then != nil && now?.model != then?.model
        doer = now?.doer(bot, models, always: differs)
        doerThen = then?.doer(bot, models, always: differs)
    }
}

/// A reminder that came.
struct Reminder: Equatable, Sendable {
    var words: String
    /// Said if Fenir was off when it should have come.
    var late: String?
    var isDone = false
    /// When it comes once more, if it was put off here.
    var again: Date?
    /// Nil once what it came from is gone. Nothing can be done with it then.
    var schedule: String?
    /// It can still be put off.
    var isFresh = true
    var isSaying = false
    var problem: String?
}

/// What the person can do with them in a chat.
enum PlanAct: Equatable, Sendable {
    enum Later: CaseIterable, Sendable {
        case minutes, hour, tomorrow

        /// On the minute.
        func from(_ now: Date, _ calendar: Calendar = .current) -> Date {
            let minute = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.up) * 60)
            return switch self {
            case .minutes: minute.addingTimeInterval(600)
            case .hour: minute.addingTimeInterval(3600)
            case .tomorrow: calendar.date(byAdding: .day, value: 1, to: minute) ?? minute.addingTimeInterval(86400)
            }
        }
    }
    /// To what a bot would like to do.
    case agree(Bool)
    case undo, done, later(Later)
}

/// The pages of what comes up and what came of it.
enum PlanPlace: Hashable, Sendable {
    case comingUp, inbox, schedule(String), zone
    /// A new one, of a scheduled task or a reminder.
    case add(isTask: Bool)
    /// As the person saw it. What they change is compared with that.
    case change(Wire.Schedule)
}

/// One thing that is in Inbox: what came of a scheduled task.
struct Came: Identifiable, Equatable, Sendable {
    /// The conversation it was done in.
    var it: Beside
    var isNew: Bool
    var said: String
    var at: Date
    var id: String { it.id }

    /// The order in which someone saw them first, as long as they look. What comes meanwhile is on top, and older ones are below.
    static func order(_ now: [String], seen: [String]) -> [String] {
        guard let last = now.lastIndex(where: seen.contains) else { return now }
        let has = Set(now), fresh = now.enumerated().filter { !seen.contains($0.element) }
        return fresh.filter { $0.offset < last }.map(\.element) + seen.filter(has.contains) + fresh.filter { $0.offset > last }.map(\.element)
    }
}

// MARK: How times are said

enum PlanTime {
    /// As a clock in that time zone shows it: Friday, January 8 at 3:00 PM.
    static func moment(_ at: Date, in zone: TimeZone, now: Date = .now) -> String {
        let style = Date.FormatStyle(timeZone: zone).weekday(.wide).month(.wide).day().hour().minute()
        return at.formatted(isThisYear(at, zone, now) ? style : style.year())
    }
    static func time(_ at: Date, in zone: TimeZone) -> String { at.formatted(Date.FormatStyle(timeZone: zone).hour().minute()) }

    /// Today, tomorrow, or Friday, January 8.
    static func day(_ at: Date, in zone: TimeZone, now: Date = .now) -> String {
        let calendar = calendar(zone)
        if calendar.isDate(at, inSameDayAs: now) { return String(localized: .dayToday) }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(at, inSameDayAs: next) { return String(localized: .dayTomorrow) }
        let style = Date.FormatStyle(timeZone: zone).weekday(.wide).month(.wide).day()
        return at.formatted(isThisYear(at, zone, now) ? style : style.year())
    }

    /// New York time, for America/New_York.
    static func name(_ zone: String) -> String {
        if zone == "UTC" || zone == "GMT" { return zone }
        return String(localized: "\(place(zone)) time", comment: "A place, whose time is meant")
    }
    /// A clock there shows something else then than one here.
    static func isElsewhere(_ zone: String, at: Date, here: TimeZone = .current) -> Bool { Self.zone(zone).secondsFromGMT(for: at) != here.secondsFromGMT(for: at) }
    static func place(_ zone: String) -> String { (zone.split(separator: "/").last.map(String.init) ?? zone).replacing("_", with: " ") }

    static func zone(_ id: String) -> TimeZone { TimeZone(identifier: id) ?? .current }

    /// "2027-01-08T15:00" as a clock shows it. The same moment in Greenwich stands for it, whatever the time zone.
    static func clock(_ at: String) -> Date? {
        let parts = at.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        guard parts.count == 5 else { return nil }
        return calendar(.gmt).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))
    }
    static func written(_ clock: Date) -> String {
        let it = calendar(.gmt).dateComponents([.year, .month, .day, .hour, .minute], from: clock)
        func two(_ n: Int?) -> String { (n ?? 0) < 10 ? "0\(n ?? 0)" : "\(n ?? 0)" }
        let year = "\(it.year ?? 0)"
        return "\(String(repeating: "0", count: max(0, 4 - year.count)))\(year)-\(two(it.month))-\(two(it.day))T\(two(it.hour)):\(two(it.minute))"
    }
    /// What a clock in this time zone shows in an hour, on the hour.
    static func soon(_ now: Date = .now, in zone: TimeZone = .current) -> Date {
        let here = now.addingTimeInterval(3600 + Double(zone.secondsFromGMT(for: now.addingTimeInterval(3600))))
        return Date(timeIntervalSince1970: (here.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
    private static func isThisYear(_ at: Date, _ zone: TimeZone, _ now: Date) -> Bool { calendar(zone).isDate(at, equalTo: now, toGranularity: .year) }
}

extension Wire.Repeat {
    /// Every week on Monday and Friday.
    var inWords: String {
        let some = (days ?? []).map { Calendar.current.weekdaySymbols[$0 % 7] }, on = some.formatted(.list(type: .and))
        switch unit {
        case "minute" where every == 60: return String(localized: "Every hour")
        case "minute" where every % 60 == 0: return String(localized: "Every \(every / 60) hours")
        case "minute": return every == 1 ? String(localized: "Every minute") : String(localized: "Every \(every) minutes")
        case "day": return every == 1 ? String(localized: "Every day") : String(localized: "Every \(every) days")
        case "week" where every == 1 && days == [1, 2, 3, 4, 5]: return String(localized: "Every weekday")
        case "week" where some.isEmpty: return every == 1 ? String(localized: "Every week") : String(localized: "Every \(every) weeks")
        case "week": return every == 1 ? String(localized: "Every week on \(on)") : String(localized: "Every \(every) weeks on \(on)")
        case "month":
            guard let nth, !some.isEmpty else { return every == 1 ? String(localized: "Every month") : String(localized: "Every \(every) months") }
            return switch (nth, every) {
            case (1, 1): String(localized: "Every month on the first \(on)")
            case (2, 1): String(localized: "Every month on the second \(on)")
            case (3, 1): String(localized: "Every month on the third \(on)")
            case (4, 1): String(localized: "Every month on the fourth \(on)")
            case (_, 1): String(localized: "Every month on the last \(on)")
            case (1, _): String(localized: "Every \(every) months on the first \(on)")
            case (2, _): String(localized: "Every \(every) months on the second \(on)")
            case (3, _): String(localized: "Every \(every) months on the third \(on)")
            case (4, _): String(localized: "Every \(every) months on the fourth \(on)")
            default: String(localized: "Every \(every) months on the last \(on)")
            }
        case "year": return every == 1 ? String(localized: "Every year") : String(localized: "Every \(every) years")
        default: return String(localized: "It comes again and again")
        }
    }
    /// The last day, if there is one.
    var ends: String? {
        guard let until, let day = PlanTime.clock("\(until)T12:00") else { return nil }
        return String(localized: "Until \(day.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide).day().year()))")
    }
}

extension Wire.Planned {
    var name: String { job?.title ?? words }

    /// The day, the time and the time zone. `next`: that time, rather than the first.
    func when(_ zone: String, next: Int? = nil, now: Date = .now) -> String {
        let moment = if let next { PlanTime.moment(Date(timeIntervalSince1970: Double(next) / 1000), in: PlanTime.zone(zone), now: now) } else { PlanTime.clock(at).map { PlanTime.moment($0, in: .gmt, now: now) } ?? at }
        return String(localized: "\(moment), \(PlanTime.name(zone))", comment: "A day and time, and whose time it is")
    }
    var ifOff: String {
        if missed == "skip" { return String(localized: "If Fenir is off then, it’s left out.") }
        return job == nil ? String(localized: "If Fenir is off then, it comes once when it’s back.") : String(localized: "If Fenir is off then, it’s done once when it’s back.")
    }
}

extension Wire.Schedule: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(version)
    }

    var name: String { job?.title ?? words }
    var nextDate: Date? { next.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
    var when: String { planned.when(zone, next: next) }

    /// What a bot would like to do with it.
    func wish(of bot: String) -> String {
        let isTask = job != nil
        return switch wants?.what {
        case nil: isTask ? String(localized: "\(bot) would set this scheduled task:") : String(localized: "\(bot) would set this reminder:")
        case "cancel": isTask ? String(localized: "\(bot) would cancel this scheduled task:") : String(localized: "\(bot) would cancel this reminder:")
        case "pause": isTask ? String(localized: "\(bot) would pause this scheduled task:") : String(localized: "\(bot) would pause this reminder:")
        case "resume": isTask ? String(localized: "\(bot) would turn this scheduled task on again:") : String(localized: "\(bot) would turn this reminder on again:")
        default: isTask ? String(localized: "\(bot) would change this scheduled task:") : String(localized: "\(bot) would change this reminder:")
        }
    }
    var yes: String {
        switch wants?.what {
        case nil: String(localized: "Set it")
        case "cancel": String(localized: "Cancel it")
        case "pause": String(localized: "Pause it")
        case "resume": String(localized: "Turn it on")
        default: String(localized: "Change it")
        }
    }
    /// What it is and how it stands.
    var kind: String {
        let isTask = job != nil
        return switch state {
        case "paused": isTask ? String(localized: "Scheduled task, paused") : String(localized: "Reminder, paused")
        case "over": isTask ? String(localized: "Scheduled task, over") : String(localized: "Reminder, over")
        case "canceled": isTask ? String(localized: "Scheduled task canceled") : String(localized: "Reminder canceled")
        case "declined": isTask ? String(localized: "Scheduled task not set") : String(localized: "Reminder not set")
        default: isTask ? String(localized: "Scheduled task") : String(localized: .reminder)
        }
    }
}

extension Wire.Errand {
    /// With which model it is done, in full: what the person agrees to is never less than what is set.
    func doer(_ bot: String, _ models: Wire.Models?, always: Bool = false) -> String? {
        guard let model else { return always ? String(localized: "The model that \(bot) uses does it.") : nil }
        let offered = models?.offered(model)
        var all = [offered.map { String(localized: "\($0.name) does it, on \($0.accountName).", comment: "A model, and the account it is on") } ?? String(localized: "\(model.model) does it, on the account \(model.account).", comment: "A model, and the ID of an account whose name isn’t known")]
        if let effort = model.effort { all.append(String(localized: "How much it thinks: \(Wire.Offered.name(effort)).")) }
        if model.fast == true { all.append(String(localized: "It is set to faster answers.")) }
        return all.joined(separator: " ")
    }

    /// Where what comes of it goes, and what else happens with it.
    func goes(_ bot: String) -> [String] {
        let place = switch to {
        case "chat": String(localized: "What comes of it goes to the chat it was asked for in.")
        case "bot-chat": String(localized: "What comes of it goes to the Bot Chat.")
        case "history": String(localized: "What comes of it stays with its schedule. You aren’t told.")
        default: String(localized: "What comes of it goes to Inbox.")
        }
        let then = act.map { String(localized: "Then \(bot) acts on it: \($0)") } ?? String(localized: "Nothing else happens with it.")
        let hears: String? = switch tell {
        case "news": String(localized: "You hear of it only when there is something to tell.")
        case "once": String(localized: "You hear of it once there is something to tell. Then it ends.")
        default: nil
        }
        return [place, then] + (hears.map { [$0] } ?? [])
    }
}

extension Wire.Coming {
    /// How it came out. `state`: of its task, while it isn't over.
    func outcome(_ task: Beside?) -> String {
        if state == "skipped" { return String(localized: "Left out, since Fenir was off.") }
        guard let run else { return done == nil ? String(localized: "It came.") : String(localized: "It came, and you marked it as done.") }
        var all: [String] = []
        if run.tried { all.append(String(localized: "You tried it.")) }
        switch run.how {
        case "done": all.append(String(localized: "It is done."))
        case "partly": all.append(String(localized: "Part of it is done."))
        case "failed": all.append(String(localized: "It didn’t get to the end."))
        case "stopped": all.append(String(localized: "It was stopped."))
        case "nothing": all.append(String(localized: "There was nothing to tell."))
        default: if run.task != nil { all.append(task.map { $0.state == .needsYou ? String(localized: "It needs you.") : $0.state == .waiting || $0.state == .queued ? String(localized: "It waits.") : String(localized: "It is working on it.") } ?? String(localized: "It is working on it.")) }
        }
        if run.old { all.append(String(localized: "It ran as it was set before you changed it.")) }
        if run.task == nil { all.append(String(localized: "It was deleted.")) } else if run.used > 0 { all.append(String(localized: "About \(run.used.formatted(.number.notation(.compactName))) tokens.")) }
        return all.joined(separator: " ")
    }
}

extension ComingUp {
    /// The next few for Home, with the day above the first of each. Days and times are those of this phone, also of one that
    /// goes by another clock, or tomorrow could stand above today.
    static func next(_ all: [Wire.Schedule], _ most: Int = 5, now: Date = .now, here: TimeZone = .current) -> [ComingUp] {
        var before: String?
        return all.filter { $0.next != nil }.prefix(most).map { one in
            let at = one.nextDate ?? now, day = PlanTime.day(at, in: here, now: now)
            defer { before = day }
            return ComingUp(id: one.id, day: day == before ? nil : day, when: PlanTime.time(at, in: here), what: one.name)
        }
    }
    struct Day: Identifiable, Equatable {
        var name: String
        var some: [Wire.Schedule]
        var id: String { name }
    }
    /// All that have a time to come, by its day here.
    static func days(_ all: [Wire.Schedule], now: Date = .now, here: TimeZone = .current) -> [Day] {
        all.reduce(into: []) { days, one in
            guard let at = one.nextDate else { return }
            let day = PlanTime.day(at, in: here, now: now)
            if let place = days.firstIndex(where: { $0.name == day }) { days[place].some.append(one) } else { days.append(Day(name: day, some: [one])) }
        }
    }
}
