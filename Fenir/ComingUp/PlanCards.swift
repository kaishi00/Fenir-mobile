import SwiftUI

/// What a reminder or scheduled task is, in full: what it does, when, how often, and what happens if Fenir is off.
struct PlanText: View {
    let plan: Wire.Planned
    /// By which its times go.
    let zone: String
    var next: Int?
    let bot: String
    /// With which model it is done.
    var doer: String?
    /// How much of a long one shows.
    var long = Long.whole
    enum Long { case whole, short, opens }
    @State private var isWhole = false
    /// Only then it is cut where it can be opened, so that nothing is hidden without a button.
    private var isLong: Bool { plan.words.count > 240 || plan.words.count(where: \.isNewline) > 5 }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let job = plan.job {
                Text(verbatim: plan.words).font(.fenir(.text, 16)).foregroundStyle(Color.ink).lineLimit(long == .whole || isWhole || long == .opens && !isLong ? nil : 6)
                if long == .opens, !isWhole, isLong { Button("Show all of it") { isWhole = true }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44) }
                Text(verbatim: job.goes(bot).joined(separator: " ")).padding(.top, 3)
                if let doer { Text(verbatim: doer) }
            }
            Text(verbatim: plan.when(zone, next: next))
            if let often = plan.repeat { Text(verbatim: often.inWords) }
            if let ends = plan.repeat?.ends { Text(verbatim: ends) }
            Text(verbatim: plan.ifOff)
        }
        .font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
    }
}

/// Under an answer: what its bot did with a reminder, or would like to. Nothing of a wish counts before the person agrees.
struct PlanningCard: View {
    let planning: Planning
    let bot: Bot
    /// Nil where all of them are on screen already.
    var seeAll: (() -> Void)?
    let act: (PlanAct) -> Void

    private var it: Wire.Schedule { planning.schedule }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if it.asks { wish } else { made }
            if let problem = planning.problem { Text(verbatim: problem).font(.fenir(.medium, 14)).foregroundStyle(Color.broken).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 5))
    }

    @ViewBuilder private var wish: some View {
        Text(verbatim: it.wish(of: bot.name)).font(.fenir(.text, 15)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
        if let set = it.wants?.set {
            part(.nowIs, it.planned, zone: it.zone, next: it.next, doer: planning.doer)
            part(.thenIs, set, zone: set.zone ?? it.zone, doer: planning.doerThen)
        } else {
            name(it.name)
            PlanText(plan: it.planned, zone: it.zone, next: it.next, bot: bot.name, doer: planning.doer)
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { answers }
            VStack(alignment: .leading, spacing: 8) { answers }
        }
        .disabled(planning.isSaying)
        .opacity(planning.isSaying ? 0.6 : 1)
    }

    @ViewBuilder private var answers: some View {
        CardButton(title: Text(verbatim: it.yes), bot: bot, atHome: false, main: true) { act(.agree(true)) }.accessibilityLabel(Text(verbatim: "\(it.yes), \(it.name)"))
        CardButton(title: Text(.no), bot: bot, atHome: false) { act(.agree(false)) }.accessibilityLabel(Text("No, \(it.name)"))
    }

    @ViewBuilder private var made: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: it.kind).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
            name(it.name)
        }
        .accessibilityElement(children: .combine)
        if it.isStill { PlanText(plan: it.planned, zone: it.zone, next: it.next, bot: bot.name, doer: planning.doer, long: .short) }
        if it.undo || seeAll != nil && it.isStill {
            HStack(spacing: 20) {
                if it.undo { quiet(.undo) { act(.undo) }.disabled(planning.isSaying).accessibilityLabel(Text("Undo, \(it.name)")) }
                if it.isStill, let seeAll { quiet(.seeAll, press: seeAll).accessibilityLabel(Text("See all that’s coming up")) }
            }
        }
    }

    private func part(_ title: LocalizedStringResource, _ plan: Wire.Planned, zone: String, next: Int? = nil, doer: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.fenir(.strong, 14)).foregroundStyle(Color.quiet)
            name(plan.name)
            PlanText(plan: plan, zone: zone, next: next, bot: bot.name, doer: doer)
        }
    }
    private func name(_ text: String) -> some View { Text(verbatim: text).font(.fenir(.strong, 17)).foregroundStyle(Color.ink).strikethrough(["canceled", "declined"].contains(it.state)).fixedSize(horizontal: false, vertical: true) }
    private func quiet(_ title: LocalizedStringResource, press: @escaping () -> Void) -> some View {
        Button(action: press) { Text(title).font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
}

/// A reminder that came.
struct ReminderCard: View {
    let reminder: Reminder
    let bot: Bot
    let act: (PlanAct) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Label { Text(.reminder) } icon: { Image(systemName: "bell") }.font(.fenir(.medium, 14)).foregroundStyle(Color.quiet)
                Text(verbatim: reminder.words).font(.fenir(.strong, 18)).foregroundStyle(reminder.isDone ? Color.quiet : .ink).fixedSize(horizontal: false, vertical: true)
                if let late = reminder.late { Text(verbatim: late).font(.fenir(.text, 15)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
                if reminder.isDone { Label { Text(.wasDone) } icon: { Image(systemName: "checkmark") }.font(.fenir(.text, 15)).foregroundStyle(Color.quiet) } else if let again = reminder.again {
                    Text("It comes again \(TranscriptTime.of(again)).").font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                }
            }
            .accessibilityElement(children: .combine)
            if !reminder.isDone, reminder.again == nil, reminder.schedule != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { buttons }
                    VStack(alignment: .leading, spacing: 8) { buttons }
                }
                .disabled(reminder.isSaying)
                .opacity(reminder.isSaying ? 0.6 : 1)
            }
            if let problem = reminder.problem { Text(verbatim: problem).font(.fenir(.medium, 14)).foregroundStyle(Color.broken).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 5))
    }

    @ViewBuilder private var buttons: some View {
        CardButton(title: Text(.reminderDone), bot: bot, atHome: false, main: true) { act(.done) }
        if reminder.isFresh {
            Menu {
                Button("In 10 minutes") { act(.later(.minutes)) }
                Button("In an hour") { act(.later(.hour)) }
                Button { act(.later(.tomorrow)) } label: { Text(.putOffTomorrow) }
            } label: {
                HStack(spacing: 7) {
                    Text("Remind me again")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .medium))
                }
                .font(.fenir(.strong, 16)).foregroundStyle(Color.ink).padding(.horizontal, 17).padding(.vertical, 8).frame(minHeight: 46)
                .background(Color.raisedMore, in: .rect(cornerRadius: 12))
            }
        }
    }
}
