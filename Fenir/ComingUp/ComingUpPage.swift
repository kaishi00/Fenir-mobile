import SwiftUI

/// What comes up and what came of it. It comes from below, over whatever is open.
struct PlanPages: View {
    let model: AppModel
    let root: PlanPlace
    /// A conversation in which something was done.
    let open: (String) -> Void
    let close: () -> Void
    @State private var path: [PlanPlace] = []

    var body: some View {
        NavigationStack(path: $path) {
            page(root)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(action: close) { Text(.close) } } }
                .navigationDestination(for: PlanPlace.self) { page($0) }
        }
        .tint(.turn)
    }

    @ViewBuilder private func page(_ place: PlanPlace) -> some View {
        if let schedules = model.household.schedules {
            switch place {
            case .comingUp: ComingUpPage(model: model, schedules: schedules) { path.append($0) }
            case .inbox: InboxPage(model: model, schedules: schedules, open: open) { path.append($0) }
            case .schedule(let id): SchedulePage(model: model, schedules: schedules, id: id, open: open) { path.append($0) }
            case .zone: ZonePage(schedules: schedules)
            case .add(let isTask): PlanForm(model: model, schedules: schedules, isTask: isTask)
            case .change(let it): PlanForm(model: model, schedules: schedules, of: it)
            }
        }
    }
}

extension AppModel {
    func bot(of it: Wire.Schedule) -> Bot? { conversations.first { $0.bot.id == it.bot }?.bot }
}

/// Said where nothing was ever there, and as long as it is on its way.
struct NotYet: View {
    let problem: String?
    let isOffline: Bool
    let again: () -> Void

    var body: some View {
        if isOffline { Text("This hasn’t been on this phone yet. It comes when the connection is back.").aside().padding(.vertical, 18) } else if let problem {
            Trouble(why: problem)
            Quiet(title: "Try again", press: again)
        } else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30) }
    }
}

/// All reminders and scheduled tasks that are still to come, by the day.
struct ComingUpPage: View {
    let model: AppModel
    let schedules: Schedules
    let go: (PlanPlace) -> Void

    var body: some View {
        SettingsPage(title: "Coming up") {
            if let all = schedules.all { list(all) } else { NotYet(problem: schedules.problem, isOffline: model.household.isOffline, again: schedules.refresh) }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add a reminder", systemImage: "bell") { go(.add(isTask: false)) }
                    Button("Add a scheduled task", systemImage: "clock") { go(.add(isTask: true)) }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel(Text("Add a reminder or a scheduled task"))
            }
        }
        .onAppear { schedules.refresh() }
    }

    @ViewBuilder private func list(_ all: Wire.Schedules) -> some View {
        let asks = all.schedules.filter(\.asks), rest = all.schedules.filter { !$0.asks }, paused = rest.filter { $0.next == nil }
        if let problem = schedules.problem, !model.household.isOffline {
            Trouble(why: problem)
            Quiet(title: "Try again", press: schedules.refresh)
        }
        if let own = all.zone.own, let here = all.zone.here { Moved(schedules: schedules, own: own, here: here) }
        if all.schedules.isEmpty {
            Text("Nothing is coming up. Fenir reminds you at the time you set, or has a bot do something then. Ask a bot, or add one here.").aside().padding(.top, 10)
            Quiet(title: "Add a reminder") { go(.add(isTask: false)) }
            Quiet(title: "Add a scheduled task") { go(.add(isTask: true)) }
        }
        if !asks.isEmpty {
            Text("Waiting for your yes").modifier(ListHead())
            ForEach(asks) { AskedPlan(model: model, schedules: schedules, it: $0).padding(.bottom, 10) }
        }
        ForEach(ComingUp.days(rest)) { day in
            Text(verbatim: day.name).modifier(ListHead())
            ForEach(day.some) { row($0) }
        }
        if !paused.isEmpty {
            Text(.pausedOnes).modifier(ListHead())
            ForEach(paused) { row($0) }
        }
        if let own = all.zone.own {
            Color.clear.frame(height: 24)
            ListRow(title: "Your time zone", sign: "globe", value: Text(verbatim: PlanTime.place(own))) { go(.zone) }
        }
        if all.schedules.contains(where: { $0.job != nil }) { Fails(schedules: schedules, now: all.fails) }
    }

    private func row(_ it: Wire.Schedule) -> some View {
        Button { go(.schedule(it.id)) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: it.name).font(.fenir(.strong, 16)).foregroundStyle(Color.ink).lineLimit(3)
                    Group {
                        if let at = it.nextDate {
                            let isElsewhere = PlanTime.isElsewhere(it.zone, at: at)
                            Text(verbatim: String(localized: "\(PlanTime.time(at, in: .current)), \(PlanTime.name(isElsewhere ? TimeZone.current.identifier : it.zone))", comment: "A time, and whose time it is"))
                            if isElsewhere { Text(verbatim: it.when) }
                        } else { Text(verbatim: it.when) }
                        if let often = it.repeat { Text(verbatim: often.inWords) }
                        if model.conversations.count > 1, let bot = model.bot(of: it) { if it.job == nil { Text("From \(bot.name)") } else { Text("\(bot.name) does it") } }
                    }
                    .font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
            }
            .padding(.vertical, 10).frame(minHeight: 58).contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .combine)
    }
}

/// A bot's wish on these pages.
struct AskedPlan: View {
    let model: AppModel
    let schedules: Schedules
    let it: Wire.Schedule
    @State private var trying = Trying()

    var body: some View {
        // The bots can come after it.
        if let bot = model.bot(of: it) {
            PlanningCard(planning: Planning(schedule: it, models: model.household.models, bot: bot.name, isSaying: trying.isBusy, problem: trying.problem), bot: bot) { act in
                if case .agree(let yes) = act { trying.go { try await schedules.answer(it, yes) } }
            }
        }
    }
}

/// Nothing moves because a phone is somewhere else. It is asked once.
private struct Moved: View {
    let schedules: Schedules
    let own: String
    let here: String
    @State private var trying = Trying()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("You seem to be on \(PlanTime.name(here)) now.").font(.fenir(.strong, 17)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text("Should reminders that repeat go by it too? They go by \(PlanTime.name(own)). What comes once keeps its moment either way.").aside()
            Group {
                Quiet(title: "Use \(PlanTime.name(here))") { trying.go { try await schedules.use(zone: here) } }
                Quiet(title: "Keep \(PlanTime.name(own))") { trying.go { try await schedules.use(zone: nil) } }
            }
            .disabled(trying.isBusy)
            Trouble(why: trying.problem)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: .rect(cornerRadius: 18)).padding(.top, 8)
    }
}

/// When a scheduled task that keeps failing is paused.
private struct Fails: View {
    let schedules: Schedules
    let now: Int?
    @State private var trying = Trying()
    /// It shows as chosen at once.
    @State private var asked: Int?

    /// 0 stands for never.
    private var shown: Int { asked ?? now ?? 0 }
    private var some: [(value: Int, name: String)] {
        Set([1, 2, 3, 5, 10] + (now.map { [$0] } ?? [])).sorted().map { ($0, $0 == 1 ? String(localized: "After a failure") : String(localized: "After \($0) failures in a row")) } + [(0, String(localized: "Never, it goes on trying"))]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("When a scheduled task keeps failing").modifier(ListHead())
            Text("It is paused, and you are told.").aside()
            Choice(title: "When a scheduled task keeps failing", value: Binding { shown } set: { chosen in
                asked = chosen
                trying.go {
                    defer { asked = nil }
                    try await schedules.pause(after: chosen == 0 ? nil : chosen)
                }
            }, some: some)
            .disabled(trying.isBusy)
            Trouble(why: trying.problem)
        }
    }
}

/// By which reminders that repeat go, also when the person travels.
struct ZonePage: View {
    let schedules: Schedules
    @State private var words = ""
    @State private var trying = Trying()
    @State private var asked: String?

    private var now: String? { asked ?? schedules.all?.zone.own }
    private var all: [String] {
        let first = [schedules.all?.zone.own, TimeZone.current.identifier].compactMap { $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let every = first + TimeZone.knownTimeZoneIdentifiers.sorted().filter { !first.contains($0) }, find = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return find.isEmpty ? every : every.filter { $0.replacing("_", with: " ").localizedStandardContains(find) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Reminders that repeat go by this, also when you travel.").aside().padding(.vertical, 8)
                Trouble(why: trying.problem)
                ForEach(all, id: \.self) { zone in
                    Button {
                        asked = zone
                        trying.go {
                            defer { asked = nil }
                            try await schedules.use(zone: zone)
                        }
                    } label: {
                        HStack {
                            Text(verbatim: zone.replacing("_", with: " ")).font(.fenir(zone == now ? .strong : .text, 17)).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                            Spacer(minLength: 12)
                            if zone == now { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.turn) }
                        }
                        .frame(minHeight: 48).contentShape(.rect)
                    }
                    .buttonStyle(Press())
                    .disabled(trying.isBusy)
                    .accessibilityAddTraits(zone == now ? .isSelected : [])
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 40)
        }
        .background(Color.page)
        .navigationTitle(Text("Your time zone"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Find a city"))
    }
}

/// One of them, what can be done with it, and all that came of it.
struct SchedulePage: View {
    let model: AppModel
    let schedules: Schedules
    let id: String
    let open: (String) -> Void
    let go: (PlanPlace) -> Void
    @State private var whole: Wire.ScheduleAndAll?
    @State private var problem: String?
    @State private var trying = Trying()
    @State private var asksToCancel = false
    @State private var turns = 0
    @Environment(\.dismiss) private var dismiss

    private struct Asked: Equatable { var all: Wire.Schedules?; var loads: Int; var turns: Int }
    /// The newer of what the list and the page say.
    private var it: Wire.Schedule? {
        guard let listed = schedules.all?.schedules.first(where: { $0.id == id }) else { return whole?.schedule }
        return whole.map { $0.schedule.version > listed.version ? $0.schedule : listed } ?? listed
    }

    var body: some View {
        SettingsPage(title: it?.job == nil ? .reminder : "Scheduled task") {
            if let it { about(it) } else { NotYet(problem: problem, isOffline: model.household.isOffline) { turns += 1 } }
        }
        .task(id: Asked(all: schedules.all, loads: schedules.loads, turns: turns)) {
            do {
                whole = try await schedules.whole(id)
                problem = nil
            } catch is CancellationError {} catch let no as Refused where no.status == 404 {
                whole = nil
                problem = String(localized: "This isn’t there any more.")
            } catch { if !Task.isCancelled { problem = error.inWords } }
        }
    }

    @ViewBuilder private func about(_ it: Wire.Schedule) -> some View {
        let bot = model.bot(of: it)?.name ?? "Fenir", isTask = it.job != nil
        if it.asks { AskedPlan(model: model, schedules: schedules, it: it) } else {
            Text(verbatim: it.name).font(.fenir(.display, 24)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true).padding(.top, 6).accessibilityAddTraits(.isHeader)
            if it.state != "on" { Text(verbatim: it.kind).font(.fenir(.medium, 15)).foregroundStyle(Color.ink).padding(.top, 4) }
            PlanText(plan: it.planned, zone: it.zone, next: it.next, bot: bot, doer: it.job?.doer(bot, model.household.models), long: .opens).padding(.top, 8)
            if model.conversations.count > 1 { Group { if isTask { Text("\(bot) does it") } else { Text("From \(bot)") } }.font(.fenir(.text, 15)).foregroundStyle(Color.quiet).padding(.top, 3) }
        }
        Trouble(why: trying.problem)
        if it.isStill {
            Color.clear.frame(height: 14)
            Group {
                ListRow(title: .change, sign: "pencil") { go(.change(it)) }
                if it.state == "paused" { ListRow(title: "Turn on again", sign: "play", line: true, leads: false) { turn(it, .resume) } } else if it.repeat != nil, it.state == "on" {
                    ListRow(title: .pause, sign: "pause", line: true, leads: false) { turn(it, .pause) }
                }
                if isTask, it.state != "proposed" { ListRow(title: "Try it now", sign: "bolt", line: true, leads: false) { turn(it, .tryNow) } }
                ListRow(title: isTask ? "Cancel this scheduled task" : "Cancel this reminder", sign: "xmark", line: true, leads: false) { asksToCancel = true }
                    .confirmationDialog(isTask ? "Cancel this scheduled task?" : "Cancel this reminder?", isPresented: $asksToCancel, titleVisibility: .visible) {
                        Button(isTask ? "Cancel this scheduled task" : "Cancel this reminder", role: .destructive) { turn(it, .cancel) }
                        Button("Keep it", role: .cancel) {}
                    }
            }
            .disabled(trying.isBusy)
        }
        Text("What came of it").modifier(ListHead())
        if let whole {
            if let problem, !model.household.isOffline {
                Trouble(why: problem)
                Quiet(title: "Try again") { turns += 1 }
            }
            if whole.used > 0 { Text("About \(whole.used.formatted(.number.notation(.compactName))) tokens in the last 30 days.").aside().padding(.bottom, 4) }
            if whole.comings.isEmpty { Text("Nothing yet.").aside() }
            ForEach(whole.comings) { came($0, it) }
        } else { NotYet(problem: problem, isOffline: model.household.isOffline) { turns += 1 } }
    }

    private func turn(_ it: Wire.Schedule, _ what: Schedules.Turn) {
        trying.go {
            try await schedules.turn(it, what)
            if what == .cancel { dismiss() } else { turns += 1 }
        }
    }

    @ViewBuilder private func came(_ one: Wire.Coming, _ it: Wire.Schedule) -> some View {
        let task = one.run?.task.flatMap { schedules.isGone(run: $0) ? nil : $0 }, due = Date(timeIntervalSince1970: Double(one.due) / 1000)
        let when = PlanTime.isElsewhere(it.zone, at: due) ? it.planned.when(it.zone, next: one.due) : PlanTime.moment(due, in: PlanTime.zone(it.zone))
        let row = HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: when).font(.fenir(.medium, 16)).foregroundStyle(Color.ink)
                Text(verbatim: one.outcome(task.flatMap(schedules.run))).font(.fenir(.text, 15)).foregroundStyle(one.run?.how == "failed" ? Color.broken : .quiet)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if task != nil { Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet) }
        }
        .padding(.vertical, 8).frame(minHeight: 48).contentShape(.rect)
        if let task { Button { open(task) } label: { row }.buttonStyle(Press()).accessibilityElement(children: .combine) } else { row.accessibilityElement(children: .combine) }
    }
}
