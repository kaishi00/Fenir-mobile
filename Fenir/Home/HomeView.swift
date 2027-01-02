import SwiftUI

/// What needs the person first, then what is going on, what is new and what comes next.
struct HomeView: View {
    let model: AppModel
    @Environment(\.dynamicTypeSize) private var textSize

    private var waiting: [Conversation] { (model.conversations + model.household.conversationsBeside).filter { $0.waiting != nil } }
    private var news: [Conversation] { model.conversations.filter { $0.activity == .hasNews } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(lead)
                    .font(.fenir(.display, 43)).tracking(-1.2).lineSpacing(-4)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .padding(.top, 6).padding(.bottom, model.household.isOffline || model.household.unsentIsOnlyHere ? 10 : 24)
                    .accessibilityAddTraits(.isHeader)
                if model.household.isExample, let end = model.household.signOut {
                    HStack(spacing: 12) {
                        Text("This is an example. Nobody in it is real.").font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Leave the example", action: end).font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44)
                    }
                    .padding(.bottom, 14)
                }
                if model.household.isOffline { note("No connection. This is what was here last.") }
                if model.household.unsentIsOnlyHere { note("This phone can’t save what waits to be sent. Keep the app open until it’s gone.") }
                if let models = model.household.models, models.models.isEmpty, models.loading.isEmpty { needsModel }
                ForEach(waiting) { conversation in
                    if let message = conversation.waiting {
                        card(conversation, message)
                            .padding(.bottom, 12)
                            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                    }
                }
                if !model.household.goingOn.isEmpty { section("Going on") }
                ForEach(model.household.goingOn) { item in
                    if let conversation = model.conversation(item.bot) {
                        row(conversation, title: item.name, press: { if model.household.isExample { model.open(conversation.id) } else { model.openBeside(item.id) } }) {
                            HStack(spacing: 7) {
                                Sign(activity: item.activity, tint: item.activity == .needsYou ? .broken : nil)
                                Text(item.state).font(.fenir(.text, 14)).foregroundStyle(item.activity == .needsYou ? Color.broken : .working).monospacedDigit()
                            }
                        }
                    }
                }
                if !news.isEmpty || !arrived.isEmpty {
                    section(.new)
                    ForEach(news) { conversation in
                        row(conversation, title: conversation.bot.name, isNew: true) {
                            Text(lastWords(conversation)).font(.fenir(.text, 16)).foregroundStyle(Color.ink).lineLimit(3)
                        }
                        .transition(.opacity)
                    }
                    ForEach(arrived) { came in
                        if let conversation = model.conversation(came.it.bot) {
                            row(conversation, title: came.it.title, isNew: true, press: { model.openTapped(came.id) }) {
                                Text(verbatim: came.said.isEmpty ? came.it.inShort : came.said).font(.fenir(.text, 16)).foregroundStyle(Color.ink).lineLimit(3)
                            }
                            .transition(.opacity)
                        }
                    }
                }
                if !model.household.comingUp.isEmpty {
                    section("Coming up")
                    next(model.household.comingUp)
                }
                if let schedules = model.household.schedules { plans(schedules) }
                if model.canListen {
                    Text("Hold a face below to talk to that bot.")
                        .font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                        .frame(maxWidth: .infinity).padding(.top, 26)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, model.safeTop + 52)
            .padding(.bottom, 150)
            .animation(Motion.isCalm ? nil : Motion.normal, value: waiting.map(\.id))
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .top) { header }
        .background(Color.page)
    }

    /// The newest of Inbox. The rest is behind its row.
    private var arrived: [Came] { model.household.schedules.map { Array($0.came.filter(\.isNew).prefix(3)) } ?? [] }

    private func next(_ all: [ComingUp]) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 12) {
            ForEach(all) { item in
                if let day = item.day { Text(verbatim: day).font(.fenir(.text, 14)).foregroundStyle(Color.quiet).gridCellColumns(2) }
                GridRow {
                    Text(item.when).foregroundStyle(Color.quiet).monospacedDigit()
                    Text(item.what).foregroundStyle(Color.ink).lineLimit(3)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.fenir(.text, 16))
        .padding(.vertical, 6)
    }

    @ViewBuilder private func plans(_ schedules: Schedules) -> some View {
        // Also when they can't be had: the pages say why, and try again.
        if schedules.all != nil || schedules.inbox != nil || schedules.problem != nil {
            let isEmpty = schedules.all?.schedules.isEmpty == true
            section("Coming up")
            if let all = schedules.all { coming(all, asks: schedules.asks.count) } else if let problem = schedules.problem, !model.household.isOffline { Text(verbatim: problem).aside().padding(.vertical, 4) }
            Button { model.stage?.openPlan(at: .comingUp) } label: { Text(isEmpty ? "Add one" : .seeAll).font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44).contentShape(.rect) }
                .buttonStyle(Press())
                .accessibilityLabel(isEmpty ? Text("Add a reminder or a scheduled task") : Text("See all that’s coming up"))
                .accessibilityIdentifier("coming-up")
            if schedules.all == nil || !schedules.came.isEmpty || schedules.all?.schedules.contains(where: { $0.job != nil }) == true {
                ListRow(title: .inbox, sign: "tray", value: schedules.unread > 0 ? Text("\(schedules.unread) new") : nil) { model.stage?.openPlan(at: .inbox) }
                    .accessibilityIdentifier("inbox")
            }
        }
    }

    @ViewBuilder private func coming(_ all: Wire.Schedules, asks: Int) -> some View {
        let some = ComingUp.next(all.schedules)
        if some.isEmpty { Text("Nothing yet. Ask a bot to remind you of something, or to do something at a set time.").aside().padding(.vertical, 4) } else { next(some) }
        if asks == 1 { Text("One waits for your yes.").font(.fenir(.medium, 15)).foregroundStyle(Color.ink).padding(.top, 4) } else if asks > 1 { Text("\(asks) wait for your yes.").font(.fenir(.medium, 15)).foregroundStyle(Color.ink).padding(.top, 4) }
        if all.zone.here != nil { Text("You seem to be somewhere else. Which time should count?").font(.fenir(.medium, 15)).foregroundStyle(Color.ink).padding(.top, 4).fixedSize(horizontal: false, vertical: true) }
    }

    private var lead: String {
        if model.household.isLoading { return String(localized: "Getting your bots.") }
        let names = model.household.needing
        switch names.count {
        case 0: return String(localized: "Nothing needs you right now.")
        case 1: return String(localized: "\(names[0]) needs you.", comment: "One bot")
        default: return String(localized: "\(names.formatted(.list(type: .and))) need you.", comment: "Several bots")
        }
    }

    private var header: some View {
        HStack {
            Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day())
                .font(.fenir(.medium, 16)).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.6)
            Spacer()
            Button { model.stage?.openSettings() } label: {
                Text(model.household.person.initial)
                    .font(.fenir(.strong, 15)).foregroundStyle(Color.ink)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: 34, height: 34)
                    .background(Color.raisedMore, in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(Press())
            .accessibilityLabel("\(model.household.person.name), settings")
            .accessibilityIdentifier("settings")
        }
        .padding(.leading, 20).padding(.trailing, 8)
        .padding(.top, model.safeTop)
        .padding(.bottom, 14)
        .background {
            LinearGradient(stops: [.init(color: .page, location: 0.85), .init(color: .page.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
        }
    }

    /// Without one, no bot can say anything.
    private var needsModel: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("What should answer?").font(.fenir(.strong, 18)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Text("Your bots need a model before they can answer: a plan you already pay for, a key, or a model at home.").font(.fenir(.text, 16)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            Button("Add a model account") { model.stage?.openSettings(at: .accounts) }.font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(minHeight: 48)
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: .rect(cornerRadius: 20)).padding(.bottom, 14)
    }

    private func note(_ text: LocalizedStringResource) -> some View {
        Text(text).font(.fenir(.medium, 15)).foregroundStyle(Color.broken)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 18)
    }

    private func section(_ title: LocalizedStringResource) -> some View {
        Text(title).font(.fenir(.strong, 15)).foregroundStyle(Color.quiet)
            .padding(.top, 22).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func card(_ conversation: Conversation, _ message: Message) -> some View {
        let bot = conversation.bot
        let shape = UnevenRoundedRectangle(topLeadingRadius: 44, bottomLeadingRadius: 9, bottomTrailingRadius: 44, topTrailingRadius: 9)
        return VStack(alignment: .leading, spacing: 9) {
            Button { open(conversation) } label: {
                HStack(spacing: 10) {
                    Avatar(bot: bot, size: 58, activity: conversation.activity, moves: true)
                        .background { Cut().fill(bot.color.words).padding(-3) }
                    Text(verbatim: conversation.beside?.title ?? bot.name).font(.fenir(.strong, 16))
                    // With large text the title says enough.
                    if !textSize.isAccessibilitySize { Text(message.about).font(.fenir(.text, 14)) }
                    Spacer(minLength: 4)
                    Text(message.at, format: .dateTime.hour().minute()).font(.fenir(.text, 14)).monospacedDigit().minimumScaleFactor(0.6)
                }
                .lineLimit(1)
                .contentShape(.rect)
            }
            .buttonStyle(Press())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the chat")
            WaitingCard(message: message, bot: bot, atHome: true) { conversation.decide(message.id, $0) }
        }
        .foregroundStyle(bot.color.words)
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { shape.fill(bot.color.color).onTapGesture { open(conversation) } }
        .clipShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card-\(conversation.bot.name)")
    }

    private func open(_ conversation: Conversation) {
        if conversation.beside == nil { model.open(conversation.id) } else { model.openBeside(conversation.id) }
    }

    private func row(_ conversation: Conversation, title: String, isNew: Bool = false, press: (() -> Void)? = nil, @ViewBuilder detail: () -> some View) -> some View {
        Button { if let press { press() } else { model.open(conversation.id) } } label: {
            HStack(alignment: isNew ? .top : .center, spacing: 12) {
                Avatar(bot: conversation.bot, size: 36, activity: isNew ? .rests : conversation.activity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.fenir(.strong, 16)).foregroundStyle(Color.ink)
                    detail()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                if isNew {
                    Sign(activity: .hasNews, size: 13).padding(.top, 8)
                } else {
                    Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
                }
            }
            .frame(minHeight: 58)
            .contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .combine)
    }

    private func lastWords(_ conversation: Conversation) -> String {
        for message in conversation.messages.reversed() {
            switch message.kind {
            case .answer(let answer) where !answer.text.isEmpty: return Written.plain(answer.text)
            case .answer(let answer): if let end = answer.end { return end.title }
            case .task(let line): return line.report.isEmpty ? line.text.isEmpty ? [line.title, line.status?.words].compactMap(\.self).joined(separator: " · ") : line.text : line.report
            case .note(let note): return note.text.isEmpty ? note.title : note.text
            default: break
            }
        }
        return ""
    }
}

extension Message {
    var about: String {
        switch kind {
        case .approval(let approval): approval.about
        case .question(let question): question.about
        default: ""
        }
    }
}
