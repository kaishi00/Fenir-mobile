import SwiftUI

/// What the models took, by day. A day sets the whole page: everything below the days is about the one that is chosen.
struct TokensPage: View {
    let model: AppModel
    @State private var all: [Wire.Spent]?
    @State private var names: [String: String]?
    @State private var problem: String?
    @State private var range = 14
    @State private var chosen: DayOfUse.ID?
    @Environment(\.layoutDirection) private var way

    var body: some View {
        SettingsPage(title: "Token usage") {
            if let all {
                if all.isEmpty { Text("No tokens in the last 30 days. Every request to a model shows up here with what it took.").aside() } else { page(all) }
            } else if let problem {
                Trouble(why: problem)
                Button("Try again") { Task { await load() } }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44)
            } else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30) }
        }
        .task { await load() }
        .refreshable { await load() }
        .sensoryFeedback(.selection, trigger: chosen)
    }

    private func load() async {
        guard let account = model.household.account else { return }
        problem = nil
        do { all = try await account.spent() } catch { if all == nil, !Task.isCancelled { problem = error.inWords } }
        if let got = try? await account.accountNames() { names = got }
    }

    @ViewBuilder private func page(_ all: [Wire.Spent]) -> some View {
        let days = DayOfUse.last(range, of: all), day = days.first { $0.id == chosen }, shown = day?.of ?? days.flatMap(\.of), sum = day?.sum ?? Took(shown)
        let when = day.map { $0.date.formatted(.dateTime.month(.abbreviated).day()) } ?? String(localized: "\(range) days")
        Picker("How far back", selection: $range) { ForEach([7, 14, 30], id: \.self) { Text("\($0) days").tag($0) } }
            .pickerStyle(.segmented).onChange(of: range) { _, _ in chosen = nil }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 9) { total(sum, when) }
            VStack(alignment: .leading, spacing: 2) { total(sum, when) }
        }
        .padding(.top, 20).padding(.bottom, 16)
        .accessibilityElement(children: .combine)
        chart(days)
        if sum.counted > 0 { whole(sum) }
        if sum.input > 0 { sent(sum, when) }
        amounts("What it was for", when, grouped(shown) { Self.work($0.purpose) }.map { ($0.key, $0.value) })
        amounts("By account", when, grouped(shown, by: \.account).map { (name($0.key), $0.value) })
        if sum.estimated > 0 || sum.unknown > 0 {
            head("Not in the total", when)
            if sum.estimated > 0 { left(.estimated, Text("About \(sum.estimated), maybe more"), "Answers without a count from the provider, such as those that were stopped or cut off.") }
            if sum.unknown > 0 { left("Not known", Text("\(sum.unknown) requests"), "Broke off before anything came back. About \(sum.unknownSent) tokens were sent.") }
        }
    }

    @ViewBuilder private func total(_ sum: Took, _ when: String) -> some View {
        if sum.counted > 0 {
            Text(sum.counted, format: .number).font(.fenir(.display, 34)).tracking(-0.8).foregroundStyle(Color.ink).contentTransition(.numericText())
            Text(chosen == nil ? "tokens, in \(when)" : "tokens, on \(when)").font(.fenir(.text, 16)).foregroundStyle(Color.quiet)
        } else { Text("No provider counted any, \(when)").font(.fenir(.text, 17)).foregroundStyle(Color.quiet) }
    }

    // MARK: The days

    private func chart(_ days: [DayOfUse]) -> some View {
        let most = max(1, days.map(\.sum.counted).max() ?? 1)
        return VStack(spacing: 6) {
            GeometryReader { space in
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(days) { day in
                        Button { choose(day.id == chosen ? nil : day.id) } label: {
                            Pile(sum: day.sum, hasMore: !day.of.isEmpty, height: 112 * CGFloat(day.sum.counted) / CGFloat(most))
                                .padding(.horizontal, max(1, min(4, 28 / CGFloat(days.count))))
                                .opacity(chosen == nil || chosen == day.id ? 1 : 0.35)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide).month(.wide).day()))
                        .accessibilityValue(day.sum.counted > 0 ? Text("\(day.sum.counted) tokens") : Text("None counted"))
                        .accessibilityAddTraits(chosen == day.id ? .isSelected : [])
                    }
                }
                .gesture(LongPressGesture(minimumDuration: 0.2).sequenced(before: DragGesture(minimumDistance: 0)).onChanged { held in
                    guard case .second(true, let drag?) = held, !days.isEmpty else { return }
                    let at = min(days.count - 1, max(0, Int((way == .rightToLeft ? space.size.width - drag.location.x : drag.location.x) / max(1, space.size.width) * CGFloat(days.count))))
                    choose(days[at].id)
                })
            }
            .frame(height: 112)
            HStack {
                Text(days.first?.date ?? .now, format: .dateTime.month(.abbreviated).day())
                Spacer()
                Text(.today)
            }
            .font(.fenir(.text, 13)).foregroundStyle(Color.quiet).accessibilityHidden(true)
        }
        .padding(.bottom, 20)
    }

    private func choose(_ day: DayOfUse.ID?) {
        if day != chosen { withAnimation(Motion.isCalm ? nil : Motion.normal) { chosen = day } }
    }

    // MARK: What it was

    @ViewBuilder private func whole(_ sum: Took) -> some View {
        let parts = Part.of(sum)
        GeometryReader { space in
            let room = space.size.width - CGFloat(parts.count - 1) * 2
            HStack(spacing: 2) { ForEach(parts) { part in Fill(kind: part.kind).frame(width: max(3, room * CGFloat(part.count) / CGFloat(sum.counted))) } }.frame(width: space.size.width, alignment: .leading)
        }
        .frame(height: 14).clipShape(.capsule).accessibilityHidden(true).padding(.bottom, 8)
        ForEach(parts) { part in
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Fill(kind: part.kind).frame(width: 10, height: 10).clipShape(.circle)
                    Text(part.name).frame(maxWidth: .infinity, alignment: .leading)
                    Text(part.count, format: .number).monospacedDigit()
                }
                .font(.fenir(.text, 16)).foregroundStyle(Color.ink)
                if part.kind == .reused { small(Text("\(Self.percent(part.count, sum.input)) of what was sent")) }
                if part.kind == .written, sum.thought > 0 { small(Text("at least \(sum.thought) of it thinking")) }
            }
            .padding(.vertical, 6).accessibilityElement(children: .combine)
        }
        if sum.reused > 0 { Text("Most providers charge much less for what they reuse.").aside().padding(.top, 6) }
    }
    private func small(_ text: Text) -> some View { text.font(.fenir(.text, 14)).foregroundStyle(Color.quiet).padding(.leading, 20) }

    @ViewBuilder private func sent(_ all: Took, _ when: String) -> some View {
        let sum = Row.withRest(all)
        let rows = Row.all.map { ($0, $0.of.reduce(0) { $0 + (sum.parts[$1] ?? 0) }) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        head("What was sent", when)
        if sum.split > 0 {
            ForEach(rows, id: \.0.id) { row, amount in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.name).frame(maxWidth: .infinity, alignment: .leading)
                        Text(Self.percent(amount, sum.split)).monospacedDigit()
                    }
                    .font(.fenir(.text, 16)).foregroundStyle(Color.ink)
                    GeometryReader { space in
                        HStack(spacing: 2) { ForEach(row.of.filter { sum.parts[$0] ?? 0 > 0 }, id: \.self) { part in Color(uiColor: Look.read).frame(width: max(2, (space.size.width - 2) * CGFloat(sum.parts[part] ?? 0) / CGFloat(sum.split))) } }.clipShape(.rect(cornerRadius: 3)).frame(width: space.size.width, alignment: .leading).background(Color.raised, in: .rect(cornerRadius: 3))
                    }
                    .frame(height: 6).accessibilityHidden(true)
                    if let more = more(row, sum) { more.font(.fenir(.text, 14)).foregroundStyle(Color.quiet) }
                }
                .padding(.vertical, 8).accessibilityElement(children: .combine)
            }
            Text("Providers only say how much was sent in all. How it splits up is Fenir’s estimate.").aside().padding(.top, 6)
        } else { Text("Fenir didn’t keep yet what these requests were made of.").aside() }
    }

    private func more(_ row: Row, _ sum: Took) -> Text? {
        guard row.id == "results" else { return row.more.map { Text($0) } }
        let results = sum.parts["results"] ?? 0, tools = sum.parts["tools"] ?? 0
        if tools == 0 { return Text("results \(Self.percent(results, sum.split))") }
        if results == 0 { return Text("descriptions \(Self.percent(tools, sum.split))") }
        return Text("results \(Self.percent(results, sum.split)), descriptions \(Self.percent(tools, sum.split))")
    }

    @ViewBuilder private func amounts(_ title: LocalizedStringResource, _ when: String, _ all: [(String, [Wire.Spent])]) -> some View {
        let rows = all.map { (name: $0.0, sum: Took($0.1)) }.sorted { ($1.sum.counted, $0.name) < ($0.sum.counted, $1.name) }
        if !rows.isEmpty {
            head(title, when)
            ForEach(rows, id: \.name) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: row.name).font(.fenir(.text, 16)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 1) {
                        if row.sum.counted > 0 {
                            Text(row.sum.counted, format: .number).font(.fenir(.text, 16)).foregroundStyle(Color.ink).monospacedDigit()
                            Self.reuse(row.sum.reuse).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                        } else { Text("None counted").font(.fenir(.text, 16)).foregroundStyle(Color.quiet) }
                    }
                }
                .padding(.vertical, 8).accessibilityElement(children: .combine)
            }
        }
    }

    private func left(_ title: LocalizedStringResource, _ amount: Text, _ why: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.fenir(.medium, 16)).foregroundStyle(Color.ink)
            amount.font(.fenir(.text, 16)).foregroundStyle(Color.ink)
            Text(why).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
        }
        .padding(.vertical, 8).accessibilityElement(children: .combine)
    }

    private func head(_ title: LocalizedStringResource, _ when: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.fenir(.display, 20)).tracking(-0.2).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            Text(verbatim: when).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
        }
        .padding(.top, 34).padding(.bottom, 6)
    }

    // MARK: Words

    private func grouped(_ all: [Wire.Spent], by key: (Wire.Spent) -> String) -> [String: [Wire.Spent]] { Dictionary(grouping: all, by: key) }
    private func name(_ account: String) -> String {
        switch account {
        case "chatgpt": String(localized: "ChatGPT plan")
        case "claude": String(localized: "Claude plan")
        default: names.map { $0[account] ?? model.household.models?.models.first { $0.ref.account == account }?.accountName ?? String(localized: "An account that isn’t there any more") } ?? String(localized: "An account")
        }
    }
    private static func work(_ purpose: String) -> String {
        switch purpose {
        case "chat": String(localized: "Answers in chats")
        case "task": String(localized: .forTasks)
        case "summary": String(localized: "Summaries of long chats")
        case "notice", "scope": String(localized: "Noticing and sorting memories")
        default: String(localized: "Other work")
        }
    }
    private static func reuse(_ of: Took.Reuse) -> Text {
        switch of {
        case .share(let share): Text("\(percent(Int(share * 10000), 10000)) reused")
        case .atLeast(let share): Text("at least \(share.formatted(.percent.precision(.fractionLength(0)))) reused")
        case .some: Text("Some reused")
        case .none: Text("Nothing reused")
        case .notKnown: Text("Reuse not known")
        }
    }
    /// Never rounded to nothing, or to all if it isn't.
    private static func percent(_ count: Int, _ of: Int) -> String {
        let share = Double(count) / Double(max(1, of)), format = FloatingPointFormatStyle<Double>.Percent.percent.precision(.fractionLength(0))
        if count < of, share < 0.01 { return String(localized: "under \(0.01.formatted(format))") }
        return (count >= of ? 1 : min(0.99, share)).formatted(format)
    }

    /// What the input was made of, as people call it. `of`: as the server does.
    private struct Row {
        let name: LocalizedStringResource
        var more: LocalizedStringResource?
        let of: [String]
        var id: String { of[0] }
        static let all = [
            Row(name: .toolsSent, of: ["results", "tools"]), Row(name: "The conversation", more: "Messages and answers", of: ["chat"]),
            Row(name: "Fenir’s own instructions", more: "The same for every bot", of: ["rules"]), Row(name: "Summaries of long chats", of: ["summary"]),
            Row(name: "Files and pictures", of: ["files"]), Row(name: "Dates and times", more: "When you wrote, and when a bot answered", of: ["times"]),
            Row(name: .memorySent, more: "Memories and passages from other chats", of: ["memory"]), Row(name: .skillsSent, more: "Their list, and those that were opened", of: ["skills"]),
            Row(name: "Personality and instructions", more: "Of each bot", of: ["bot"]), Row(name: "About you", of: ["about"]),
            Row(name: "Anything else", more: "Parts that this app doesn’t know yet", of: ["rest"]),
        ]
        /// A newer Fenir can send something that isn't in this list. It is counted all the same.
        static func withRest(_ sum: Took) -> Took {
            let known = all.flatMap(\.of).reduce(0) { $0 + (sum.parts[$1] ?? 0) }
            var sum = sum
            if sum.split > known { sum.parts["rest", default: 0] += sum.split - known }
            return sum
        }
    }
}

/// What was counted, in the same colors in the days and in the bar.
private struct Part: Identifiable {
    enum Kind { case reused, new, notKnown, written }
    let kind: Kind
    let name: LocalizedStringResource
    let count: Int
    var id: Kind { kind }

    static func of(_ sum: Took) -> [Part] {
        [Part(kind: .reused, name: "Sent, and reused from before", count: sum.reused), Part(kind: .new, name: "Sent, not reused", count: sum.told - sum.reused),
         Part(kind: .notKnown, name: "Sent, reuse not known", count: sum.input - sum.told), Part(kind: .written, name: "Written by the models", count: sum.output)].filter { $0.count > 0 }
    }
}

private struct Fill: View {
    let kind: Part.Kind
    var body: some View {
        switch kind {
        case .reused: Color(uiColor: Look.readBefore)
        case .new: Color(uiColor: Look.read)
        case .notKnown: Color.clear.overlay { Rectangle().strokeBorder(Color(uiColor: Look.read), lineWidth: 1.5) }
        case .written: Color.ink
        }
    }
}

/// One day: what was sent at the bottom, what was written on top.
private struct Pile: View {
    let sum: Took
    /// Something was asked, also if nobody counted it.
    let hasMore: Bool
    let height: CGFloat
    var body: some View {
        if sum.counted > 0 {
            let parts = Part.of(sum)
            VStack(spacing: 0) { ForEach(parts.reversed()) { part in Fill(kind: part.kind).frame(height: max(1, height * CGFloat(part.count) / CGFloat(sum.counted))) } }.clipShape(.rect(cornerRadius: 3))
        } else { Rectangle().fill(hasMore ? Color.quiet : Color.edge).frame(height: 2) }
    }
}
