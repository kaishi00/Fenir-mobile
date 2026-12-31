import SwiftUI

/// What needs the person first, then what is going on, what is new and what comes next.
struct HomeView: View {
    let model: AppModel
    @Environment(\.dynamicTypeSize) private var textSize

    private var waiting: [Conversation] { model.conversations.filter { $0.waiting != nil } }
    private var news: [Conversation] { model.conversations.filter { $0.activity == .hasNews } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(lead)
                    .font(.fenir(.display, 43)).tracking(-1.2).lineSpacing(-4)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .padding(.top, 6).padding(.bottom, 24)
                    .accessibilityAddTraits(.isHeader)
                ForEach(waiting) { conversation in
                    if let message = conversation.waiting {
                        card(conversation, message)
                            .padding(.bottom, 12)
                            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                    }
                }
                section("Going on")
                ForEach(model.household.goingOn) { item in
                    if let conversation = model.conversation(item.bot) {
                        row(conversation, title: item.name) {
                            HStack(spacing: 7) {
                                Sign(activity: .works(""))
                                Text(item.state).font(.fenir(.text, 14)).foregroundStyle(Color.working).monospacedDigit()
                            }
                        }
                    }
                }
                if !news.isEmpty {
                    section("New")
                    ForEach(news) { conversation in
                        row(conversation, title: conversation.bot.name, isNew: true) {
                            Text(lastWords(conversation)).font(.fenir(.text, 16)).foregroundStyle(Color.ink).lineLimit(3)
                        }
                        .transition(.opacity)
                    }
                }
                section("Coming up")
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 12) {
                    ForEach(model.household.comingUp) { item in
                        GridRow {
                            Text(item.when).foregroundStyle(Color.quiet).monospacedDigit()
                            Text(item.what).foregroundStyle(Color.ink)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.fenir(.text, 16))
                .padding(.vertical, 6)
                Text("Hold a face below to talk to that bot.")
                    .font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                    .frame(maxWidth: .infinity).padding(.top, 26)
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

    private var lead: String {
        let names = waiting.map(\.bot.name)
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

    private func section(_ title: LocalizedStringResource) -> some View {
        Text(title).font(.fenir(.strong, 15)).foregroundStyle(Color.quiet)
            .padding(.top, 22).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func card(_ conversation: Conversation, _ message: Message) -> some View {
        let bot = conversation.bot
        let shape = UnevenRoundedRectangle(topLeadingRadius: 44, bottomLeadingRadius: 9, bottomTrailingRadius: 44, topTrailingRadius: 9)
        return VStack(alignment: .leading, spacing: 9) {
            Button { model.open(conversation.id) } label: {
                HStack(spacing: 10) {
                    Avatar(bot: bot, size: 58, activity: conversation.activity)
                        .background { Cut().fill(bot.color.words).padding(-3) }
                    Text(bot.name).font(.fenir(.strong, 16))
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
        .background { shape.fill(bot.color.color).onTapGesture { model.open(conversation.id) } }
        .clipShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card-\(conversation.id)")
    }

    private func row(_ conversation: Conversation, title: String, isNew: Bool = false, @ViewBuilder detail: () -> some View) -> some View {
        Button { model.open(conversation.id) } label: {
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
            if case .answer(let answer) = message.kind { return answer.text }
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
