import SwiftUI

/// Which model answers for a bot, and how: what the chosen one can do, then those that were pinned, then all of them.
struct ModelPage: View {
    let model: AppModel
    let bot: String
    /// For its tasks, where none means that of the chat.
    let forTasks: Bool
    /// Chosen for something else, such as a scheduled task, where none means that of the bot.
    var picked: Binding<ModelChoice?>?
    @State private var words = ""
    /// It shows as chosen at once, while Fenir saves it.
    @State private var asked: ModelChoice??
    @State private var turn = 0
    @State private var problem: String?

    private var own: OwnBot? { model.household.owns[bot] }
    private var models: Wire.Models? { model.household.models }
    private var now: ModelChoice? { if let picked { picked.wrappedValue } else { saved } }
    private var saved: ModelChoice? { asked ?? (forTasks ? own?.taskModel : own?.model) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let problem { Text(verbatim: problem).font(.fenir(.medium, 15)).foregroundStyle(Color.broken).padding(.vertical, 12) }
                if let models { page(models) } else if problem == nil { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30) } else {
                    Button("Try again") { load() }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 32)
        }
        .background(Color.raised)
        .navigationTitle(forTasks && picked == nil ? Text("Model for tasks") : Text(.model))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text("Find a model"))
        .onAppear(perform: load)
    }

    @ViewBuilder private func page(_ models: Wire.Models) -> some View {
        let find = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if !find.isEmpty {
            let found = models.models.filter { "\($0.name) \($0.accountName)".localizedStandardContains(find) }
            if found.isEmpty { Text("No model is called that.").font(.fenir(.text, 16)).foregroundStyle(Color.quiet).padding(.vertical, 18) }
            ForEach(found, id: \.key) { row($0, place: true) }
        } else {
            if let own, !forTasks, let other = own.chatModel, other != own.model {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Its chat goes by another one, \(models.name(of: other)), that was chosen only for it.").font(.fenir(.text, 15)).foregroundStyle(Color.ink)
                    Button("Use the bot’s there too") { run { try await $0.useBotsModel(in: bot) } }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44)
                }
                .padding(.top, 14)
            }
            if let now {
                if let chosen = models.offered(now) { Tuning(of: chosen, now: now) { choose($0) } } else {
                    Text("\(now.model) isn’t there any more. Choose another one.").font(.fenir(.text, 16)).foregroundStyle(Color.broken).padding(.vertical, 14)
                }
            }
            if forTasks {
                head("Without one of its own")
                line(title: picked == nil ? Text("The one of the chat it belongs to") : Text("The one \(model.conversation(bot)?.bot.name ?? "Fenir") uses"), under: nil, on: now == nil) { choose(nil) }
            }
            let pinned = models.pins.compactMap(models.offered)
            if !pinned.isEmpty {
                head(.pinned)
                ForEach(pinned, id: \.key) { row($0, place: true) }
            }
            ForEach(accounts(models), id: \.first?.ref.account) { some in
                Text(verbatim: some.first.map(Self.place) ?? "").modifier(ListHead())
                ForEach(some, id: \.key) { row($0, place: false) }
            }
            if models.models.isEmpty, models.loading.isEmpty { Text("Fenir can’t answer before it has a model. They are added in the settings of its web app.").font(.fenir(.text, 16)).foregroundStyle(Color.quiet).padding(.vertical, 18) }
            if !models.loading.isEmpty { Text("More models are on their way.").font(.fenir(.text, 15)).foregroundStyle(Color.quiet).padding(.vertical, 14) }
            ForEach(Array(Set(models.problems.map(\.why))).sorted(), id: \.self) { Text(verbatim: $0).font(.fenir(.text, 15)).foregroundStyle(Color.quiet).padding(.top, 10) }
        }
    }

    private func accounts(_ models: Wire.Models) -> [[Wire.Offered]] {
        var all: [[Wire.Offered]] = [], at: [String: Int] = [:]
        for one in models.models {
            if let place = at[one.ref.account] { all[place].append(one) } else {
                at[one.ref.account] = all.count
                all.append([one])
            }
        }
        return all
    }
    private static func place(_ one: Wire.Offered) -> String { one.from.map { String(localized: "\(one.accountName), from \($0)") } ?? one.accountName }

    private func head(_ text: LocalizedStringResource) -> some View { Text(text).modifier(ListHead()) }

    private func row(_ one: Wire.Offered, place: Bool) -> some View {
        let pin = models?.pin(of: one)
        return line(title: Text(verbatim: one.name), under: place ? Self.place(one) : nil, on: now.map(one.isSame) == true) {
            // One that is pinned comes back as it was used last.
            if now.map(one.isSame) != true { choose(one.choice(like: pin)) }
        }
        .contextMenu { Button(pin == nil ? "Pin it" : "Take the pin off", systemImage: pin == nil ? "pin" : "pin.slash") { run { try await $0.pin(pin ?? one.choice(like: now.map(one.isSame) == true ? now : nil), pin == nil) } } }
    }

    private func line(title: Text, under: String?, on: Bool, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    title.font(.fenir(on ? .strong : .text, 17)).foregroundStyle(Color.ink)
                    if let under { Text(verbatim: under).font(.fenir(.text, 14)).foregroundStyle(Color.quiet) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.turn) }
            }
            .padding(.vertical, 8).frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() {
        problem = nil
        Task {
            do { try await model.household.caring?.loadModels() } catch { if models == nil { problem = error.inWords } }
        }
    }

    private func choose(_ choice: ModelChoice?) {
        if let picked { return picked.wrappedValue = choice }
        guard let caring = model.household.caring else { return }
        asked = .some(choice)
        turn += 1
        problem = nil
        let mine = turn
        Task {
            // One that was only passed over never goes out.
            try? await Task.sleep(for: .milliseconds(250))
            guard mine == turn else { return }
            do { try await caring.change(forTasks ? BotChange(taskModel: .some(choice)) : BotChange(model: choice), of: bot) } catch { if mine == turn { problem = error.inWords } }
            if mine == turn { asked = nil }
        }
    }

    private func run(_ f: @escaping @MainActor (any Caring) async throws -> Void) {
        guard let caring = model.household.caring else { return }
        problem = nil
        Task { do { try await f(caring) } catch { problem = error.inWords } }
    }
}

struct ListHead: ViewModifier {
    var isFirst = false
    func body(content: Content) -> some View { content.font(.fenir(.strong, 15)).foregroundStyle(Color.quiet).padding(.top, isFirst ? 0 : 22).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
}

extension Wire.Offered { var key: String { "\(ref.account) \(ref.model)" } }

/// How much the chosen one thinks, and whether it answers faster for more: only what it has.
private struct Tuning: View {
    let of: Wire.Offered
    let now: ModelChoice
    let choose: (ModelChoice) -> Void

    init(of: Wire.Offered, now: ModelChoice, choose: @escaping (ModelChoice) -> Void) { (self.of, self.now, self.choose) = (of, now, choose) }

    var body: some View {
        let isFast = now.fast == true && of.fast != nil
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: of.name).font(.fenir(.display, 21)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            if !of.efforts.isEmpty {
                let effort = now.effort.flatMap { of.efforts.contains($0) ? $0 : nil }
                HStack {
                    Text("How much it thinks").font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                    Spacer(minLength: 12)
                    Menu {
                        Picker("How much it thinks", selection: Binding { effort ?? "" } set: { choose(of.with(effort: $0.isEmpty ? nil : $0, fast: isFast)) }) {
                            Text(of.effort.map { "As it does by itself: \(Self.name($0))" } ?? "As it does by itself").tag("")
                            ForEach(of.efforts.filter { $0 != of.effort }, id: \.self) { Text(verbatim: Self.name($0)).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: effort.map(Self.name) ?? of.effort.map(Self.name) ?? String(localized: "By itself"))
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .medium))
                        }
                        .font(.fenir(.medium, 16)).foregroundStyle(Color.turn).frame(minHeight: 44)
                    }
                }
                if of.guessed == true { Text("Fenir can’t tell which of these it has. If one doesn’t work, choose another.").font(.fenir(.text, 14)).foregroundStyle(Color.quiet) }
            }
            if let fast = of.fast {
                Toggle(isOn: Binding { isFast } set: { choose(of.with(effort: now.effort, fast: $0)) }) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Faster answers").font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                        Text(verbatim: Self.costs(fast)).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                    }
                }
                .tint(.turn).frame(minHeight: 48)
            }
        }
        .padding(.top, 14)
    }

    /// A newer Fenir may know others.
    static func name(_ effort: String) -> String {
        switch effort {
        case "off": String(localized: .effortOff)
        case "minimal": String(localized: .effortMinimal)
        case "low": String(localized: .effortLow)
        case "medium": String(localized: .effortMedium)
        case "high": String(localized: .effortHigh)
        case "xhigh": String(localized: "Extra high")
        case "max": String(localized: .effortMost)
        default: effort
        }
    }

    static func costs(_ fast: Wire.Offered.Fast) -> String {
        switch fast.costs {
        case "plan": String(localized: "The plan runs out sooner.")
        case "credits": String(localized: "It is paid for on top of the plan.")
        default: fast.times.map { String(localized: "About \($0.formatted()) times the price.") } ?? String(localized: "It costs more.")
        }
    }
}
