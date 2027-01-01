import SwiftUI

/// What belongs to a bot, behind its name and face in the chat's header. It comes up from below.
struct BotPage: View {
    let conversation: Conversation
    /// The example's. Of a real bot only what is known is here.
    let facts: BotFacts?
    var isExample = false
    let close: () -> Void
    @State private var taps = 0

    var body: some View {
        ScrollView { BotPageContent(conversation: conversation, facts: facts, isExample: isExample, close: close) { taps += 1 } }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .modifier(NotInThisTest(taps: taps))
    }
}

/// By itself, because the sheet is as tall as this.
struct BotPageContent: View {
    let conversation: Conversation
    /// The example's. Of a real bot only what is known is here.
    let facts: BotFacts?
    var isExample = false
    let close: () -> Void
    let press: () -> Void

    var body: some View {
        let bot = conversation.bot
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Avatar(bot: bot, size: 72, activity: conversation.activity, awake: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bot.name).font(.fenir(.display, 28)).tracking(-0.5).foregroundStyle(Color.ink)
                    Text(bot.role).font(.fenir(.text, 16)).foregroundStyle(Color.quiet)
                    if conversation.activity != .rests {
                        HStack(spacing: 7) {
                            Sign(activity: conversation.activity, size: 14)
                            Text(conversation.activity.words(role: bot.role)).font(.fenir(.text, 15)).foregroundStyle(Color.ink)
                        }
                        .padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink)
                        .frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityLabel(Text(.close))
                .accessibilityIdentifier("bot-page-close")
                .padding(.trailing, -12)
            }
            .padding(.bottom, 16)
            if isExample, let facts { rows(bot, facts) } else if let facts {
                ListRow(title: .model, sign: "cpu", value: Text(verbatim: facts.model))
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 12)
    }

    @ViewBuilder private func rows(_ bot: Bot, _ facts: BotFacts) -> some View {
        ListRow(title: .picture, sign: "photo", value: Text("Your own"), press: press)
        ListRow(title: .color, sign: "paintpalette", value: Text("From the picture"), line: true, press: press) {
            Cut().fill(bot.color.color).frame(width: 22, height: 22)
        }
        ListRow(title: "Job and personality", sign: "text.quote", line: true, press: press)
        ListRow(title: .model, sign: "cpu", value: Text(verbatim: facts.model), line: true, press: press)
        Color.clear.frame(height: 20)
        ListRow(title: "What it remembers", sign: "bookmark", value: count(facts.memories), press: press)
        ListRow(title: .tasks, sign: "checklist", value: count(facts.tasks), line: true, press: press)
        ListRow(title: .sessions, sign: "bubble.left.and.bubble.right", value: count(facts.sessions), line: true, press: press)
        ListRow(title: .files, sign: "doc", value: count(facts.files), line: true, press: press)
    }

    private func count(_ number: Int) -> Text { number == 0 ? Text("None yet") : Text(number, format: .number) }
}
