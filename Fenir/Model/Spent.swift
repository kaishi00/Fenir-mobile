import Foundation

/// What requests to models took, added up. What a provider counted, what Fenir estimates and what nobody knows stay
/// apart, and none of them is ever added to another.
struct Took: Equatable, Sendable {
    var input = 0, output = 0
    /// Of the input whose provider says so, how much there was and how much of it was reused.
    var told = 0, reused = 0
    var thought = 0
    /// What the input was made of, as Fenir estimates it, and how much of it that is known for.
    var parts: [String: Int] = [:], split = 0
    var estimated = 0
    /// Requests that broke off, and about how much they sent.
    var unknown = 0, unknownSent = 0

    var counted: Int { input + output }

    init(_ all: some Sequence<Wire.Spent> = []) {
        for one in all {
            let final = one.totals.final
            input += final.input
            output += final.output
            reused += final.cached ?? 0
            // An older Fenir doesn't say more than what was reused.
            told += one.made?.told ?? final.cached ?? 0
            thought += one.made?.thought ?? 0
            split += one.made?.split ?? 0
            parts.merge(one.made?.parts ?? [:]) { $0 + $1 }
            estimated += one.totals.estimated.input + one.totals.estimated.output
            unknown += one.totals.unknown.requests
            unknownSent += one.totals.unknown.input
        }
    }

    /// Of all that was sent. Where only some requests say it, that is the least it can be.
    enum Reuse: Equatable { case share(Double), atLeast(Double), some, none, notKnown }
    var reuse: Reuse {
        if told >= input { return reused > 0 ? .share(Double(reused) / Double(max(1, input))) : told > 0 ? Reuse.none : .notKnown }
        if reused == 0 { return .notKnown }
        let least = reused * 100 / input
        return least > 0 ? .atLeast(Double(least) / 100) : .some
    }
}

/// One day as it was where the phone is.
struct DayOfUse: Equatable, Identifiable {
    /// As the server names it, such as 2027-01-31.
    let id: String
    let date: Date
    let of: [Wire.Spent]
    let sum: Took

    /// The last ones, with those on which nothing was asked. The oldest first.
    static func last(_ count: Int, of all: [Wire.Spent], now: Date = .now, calendar: Calendar = .current) -> [DayOfUse] {
        // The server's days are those of the calendar that everyone writes dates in, whatever the phone shows.
        var days = Calendar(identifier: .gregorian)
        days.timeZone = calendar.timeZone
        let by = Dictionary(grouping: all, by: \.day), today = days.startOfDay(for: now)
        return (0..<count).reversed().compactMap { back in
            guard let date = days.date(byAdding: .day, value: -back, to: today) else { return nil }
            let at = days.dateComponents([.year, .month, .day], from: date), id = String(format: "%04d-%02d-%02d", at.year ?? 0, at.month ?? 0, at.day ?? 0)
            return DayOfUse(id: id, date: date, of: by[id] ?? [], sum: Took(by[id] ?? []))
        }
    }
}
