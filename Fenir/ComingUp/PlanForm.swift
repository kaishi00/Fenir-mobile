import SwiftUI

/// To set a reminder or a scheduled task, or to change one.
struct PlanForm: View {
    let model: AppModel
    let schedules: Schedules
    /// The one that is changed, as it was when the form opened. Someone else's change since then is never overwritten: the server refuses.
    private let before: Wire.Schedule?
    private let isTask: Bool
    @State private var words: String
    /// As a clock shows it. The same moment in Greenwich stands for it.
    @State private var at: Date
    /// What stood there before they chose a time.
    @State private var suggested: Date
    @State private var often: Wire.Repeat?
    @State private var missed: String
    /// The chat of the one that does it.
    @State private var bot: String
    @State private var title: String
    @State private var to: String
    @State private var tell: String
    @State private var acts: Bool
    @State private var act: String
    @State private var choice: ModelChoice?
    @State private var setting = Schedules.Setting()
    @State private var trying = Trying()
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, schedules: Schedules, isTask: Bool = false, of before: Wire.Schedule? = nil) {
        (self.model, self.schedules, self.before, self.isTask) = (model, schedules, before, before.map { $0.job != nil } ?? isTask)
        // One that was left before it was known whether it is there.
        let left = before == nil ? schedules.unsure[isTask] : nil, was = before?.planned ?? left?.plan
        let job = was?.job, at = was.flatMap { PlanTime.clock($0.at) } ?? PlanTime.soon()
        if let left { _setting = State(initialValue: left.setting) }
        _words = State(initialValue: was?.words ?? "")
        _at = State(initialValue: at)
        _suggested = State(initialValue: at)
        _often = State(initialValue: was?.repeat)
        _missed = State(initialValue: was?.missed ?? "once")
        _bot = State(initialValue: left?.bot ?? Self.chat(of: before, in: model))
        _title = State(initialValue: job?.title ?? "")
        _to = State(initialValue: job?.to ?? "inbox")
        _tell = State(initialValue: job?.tell ?? "always")
        _acts = State(initialValue: job?.act != nil)
        _act = State(initialValue: job?.act ?? "")
        _choice = State(initialValue: job?.model)
    }

    private static func chat(of before: Wire.Schedule?, in model: AppModel) -> String {
        if let before { return model.conversations.first { $0.bot.id == before.bot }?.id ?? "" }
        return model.currentBot ?? model.conversations.first?.id ?? ""
    }
    private static func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var plan: Wire.Planned {
        let job = isTask ? Wire.Errand(title: Self.clean(title), to: to, act: acts ? Self.clean(act) : nil, tell: often == nil ? "always" : tell, model: choice) : nil
        return Wire.Planned(words: Self.clean(words), at: PlanTime.written(at), zone: before?.zone, repeat: often, missed: missed, job: job)
    }
    /// What happens once is meant for where the person is now. What repeats goes by their own time zone.
    private var zone: String { before?.zone ?? setting.zone ?? (often == nil ? nil : schedules.all?.zone.own) ?? TimeZone.current.identifier }
    private var lacks: Bool { Self.clean(words).isEmpty || bot.isEmpty || isTask && (Self.clean(title).isEmpty || acts && Self.clean(act).isEmpty) }
    private var isChanged: Bool { before.map { $0.planned.body != plan.body } ?? !(words + title + act).isEmpty }
    private var name: String { model.conversation(bot)?.bot.name ?? "Fenir" }

    /// The usual ones, and what was set otherwise, such as by a bot.
    private var choices: [Wire.Repeat?] {
        let usual: [Wire.Repeat?] = [nil, .init(unit: "day", every: 1), .init(unit: "week", every: 1, days: [1, 2, 3, 4, 5]), .init(unit: "week", every: 1), .init(unit: "week", every: 2), .init(unit: "month", every: 1), .init(unit: "year", every: 1)]
        return usual.contains(before?.repeat) ? usual : usual + [before?.repeat]
    }

    var body: some View {
        SettingsPage(title: page) {
            // What is changed while it is being saved would be lost, and so it would until it is known whether it was.
            Group {
                if isTask {
                    head(.taskName)
                    TextField("The name of this scheduled task", text: $title, prompt: Text(verbatim: "")).focused($isWriting).modifier(PlaceToWrite(color: .raised))
                    head("What it should do")
                    TextField("What it should do", text: $words, prompt: Text(verbatim: ""), axis: .vertical).lineLimit(3...12).modifier(PlaceToWrite(color: .raised))
                } else {
                    head("What to remind you of")
                    TextField("What to remind you of", text: $words, prompt: Text(verbatim: ""), axis: .vertical).lineLimit(1...6).focused($isWriting).modifier(PlaceToWrite(color: .raised))
                }
                when
                choosing("If Fenir is off then", $missed, [
                    ("once", isTask ? String(localized: "Do it once it’s back") : String(localized: "Remind me once it’s back")),
                    ("skip", String(localized: "Leave it out"))
                ])
                if before == nil, model.conversations.count > 1 {
                    choosing(isTask ? "Who does it" : "In the Bot Chat with", $bot, model.conversations.map { ($0.id, $0.bot.name) })
                }
                if isTask { task }
            }
            .disabled(trying.isBusy || setting.mayBeThere)
            if setting.mayBeThere, !trying.isBusy {
                Trouble(why: Self.unsure)
                if trying.problem != Self.unsure { Trouble(why: trying.problem) }
            } else { Trouble(why: trying.problem) }
            Go(title: before == nil ? "Set it" : "Save it", busy: "Saving it", trying: trying, isOff: lacks || !isChanged, press: save)
            if setting.mayBeThere, !trying.isBusy {
                Quiet(title: "Leave it, and look under Coming up") {
                    schedules.forgetUnsure(isTask: isTask)
                    schedules.refresh()
                    dismiss()
                }
            }
        }
        .interactiveDismissDisabled(isChanged)
        .onAppear { if before == nil { isWriting = true } }
        // The bots can come after the form.
        .onChange(of: model.conversations.map(\.id), initial: true) { if bot.isEmpty { bot = Self.chat(of: before, in: model) } }
        .onChange(of: zone) {
            guard before == nil, at == suggested, !setting.mayBeThere else { return }
            at = PlanTime.soon(in: PlanTime.zone(zone))
            suggested = at
        }
    }

    private static var unsure: String { String(localized: "No answer came, so it isn’t certain that it was set. Press the button again. It is never set twice, and you can change it afterwards.") }

    private var page: LocalizedStringResource {
        if before != nil { return isTask ? "Change a scheduled task" : "Change a reminder" }
        return isTask ? "New scheduled task" : "New reminder"
    }

    @ViewBuilder private var clock: some View {
        DatePicker(selection: $at, displayedComponents: .date) { Text(often == nil ? .firstWhen : "First time") }.labelsHidden().fixedSize()
        DatePicker(selection: $at, displayedComponents: .hourAndMinute) { Text(.timeOfDay) }.labelsHidden().fixedSize()
    }

    @ViewBuilder private var when: some View {
        head(often == nil ? .firstWhen : "First time")
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { clock }
            VStack(alignment: .leading, spacing: 8) { clock }
        }
        .environment(\.timeZone, .gmt) // the clock is shown as it was set, wherever this phone is
        .frame(minHeight: 48)
        Text(verbatim: plan.when(zone)).aside()
        choosing("How often", $often, choices.map { ($0, $0?.inWords ?? String(localized: .onlyOnce)) })
        if let ends = often?.ends { Text(verbatim: ends).aside() }
    }

    @ViewBuilder private var task: some View {
        choosing("What comes of it goes to", $to, [
            ("inbox", String(localized: .inbox)),
            ("bot-chat", String(localized: "The Bot Chat"))
        ] + (before?.job?.to == "chat" ? [("chat", String(localized: "The chat it was asked for in"))] : []) + [
            ("history", String(localized: "Only its schedule, without telling me"))
        ])
        if often != nil {
            choosing("You hear of it", $tell, [
                ("always", String(localized: "Each time")),
                ("news", String(localized: "Only when there is something to tell")),
                ("once", String(localized: "Once there is something to tell, then it ends"))
            ])
        }
        NavigationLink {
            ModelPage(model: model, bot: bot, forTasks: true, picked: $choice)
        } label: {
            HStack {
                Text(.model).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                Spacer(minLength: 12)
                Text(verbatim: choice.map { model.household.models?.name(of: $0) ?? $0.model } ?? String(localized: "The one \(name) uses")).font(.fenir(.text, 15)).foregroundStyle(Color.quiet).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
            }
            .frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(Press())
        .padding(.top, 8)
        if let paid = model.household.owns[bot].flatMap({ choice ?? $0.taskModel ?? $0.model })?.account, let plan = ["claude": "Claude", "chatgpt": "ChatGPT"][paid] { Text("Each time uses some of what your \(plan) plan allows.").aside() }
        Turn(title: "Let \(name) act on what comes of it", more: Text("Without this you only get to read it, and no further model is asked."), isOn: acts) { acts = $0 }
        if acts { TextField("What \(name) should do with it", text: $act, prompt: Text("What \(name) should do with it").foregroundStyle(Color.quiet.opacity(0.6)), axis: .vertical).lineLimit(2...8).modifier(PlaceToWrite(color: .raised)) }
    }

    private func head(_ text: LocalizedStringResource) -> some View { Text(text).modifier(ListHead()).accessibilityHidden(true) }

    private func choosing<Value: Hashable>(_ title: LocalizedStringResource, _ value: Binding<Value>, _ some: [(value: Value, name: String)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            head(title)
            Choice(title: title, value: value, some: some)
        }
    }

    private func save() {
        isWriting = false
        let plan = plan, bot = bot
        trying.go(unsure: before == nil ? Self.unsure : String(localized: "No answer came, so it isn’t certain that it was saved. Press the button again, or look at it under Coming up.")) {
            var setting = setting
            defer { self.setting = setting } // also when no answer came
            if let before { try await schedules.change(before, to: plan) } else { try await schedules.set(plan, with: bot, &setting) }
            dismiss()
        }
    }
}

/// What is chosen, and the others behind it. The system's own button for this draws one of several lines over what is above
/// it, and in its own letters.
struct Choice<Value: Hashable>: View {
    let title: LocalizedStringResource
    let value: Binding<Value>
    let some: [(value: Value, name: String)]

    var body: some View {
        let now = some.first { $0.value == value.wrappedValue }?.name ?? ""
        Menu {
            Picker(selection: value) { ForEach(some, id: \.value) { Text(verbatim: $0.name).tag($0.value) } } label: { Text(title) }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: now).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .medium))
            }
            .font(.fenir(.text, 17)).foregroundStyle(Color.turn).padding(.vertical, 8).frame(minHeight: 44).contentShape(.rect)
        }
        .accessibilityLabel(Text(title)).accessibilityValue(Text(verbatim: now))
    }
}
