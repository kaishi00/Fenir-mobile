import SwiftUI

/// What is behind the rows of a bot's page.
enum BotPlace: Hashable { case picture, texts, model, taskModel, memories, tasks, sessions }

/// What belongs to a bot, behind its name and face in the chat's header. It comes up from below.
struct BotPage: View {
    let model: AppModel
    let conversation: Conversation
    let facts: BotFacts?
    /// One of its lists opens, and needs all the room there is.
    let grow: (Bool) -> Void
    let open: (String) -> Void
    let close: () -> Void
    @State private var taps = 0
    @State private var path: [BotPlace] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                BotPageContent(conversation: conversation, facts: facts, isExample: model.household.isExample, besides: model.household.besides.filter { $0.bot == conversation.id }, own: model.household.owns[conversation.id], models: model.household.models, close: close, go: { path = [$0] }) { taps += 1 }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.raised)
            .modifier(NotInThisTest(taps: taps))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: BotPlace.self) { place in
                switch place {
                case .tasks: BesidesPage(model: model, bot: conversation.id, list: .tasks, open: open)
                case .sessions: BesidesPage(model: model, bot: conversation.id, list: .sessions, open: open)
                case .picture: PicturePage(model: model, bot: conversation.id)
                case .texts: TextsPage(model: model, bot: conversation.id)
                case .model: ModelPage(model: model, bot: conversation.id, forTasks: false)
                case .taskModel: ModelPage(model: model, bot: conversation.id, forTasks: true)
                case .memories: MemoriesPage(model: model, bot: conversation.id)
                }
            }
        }
        .tint(.turn)
        .onChange(of: path) { _, now in grow(!now.isEmpty) }
        .task { try? await model.household.caring?.loadModels() } // so that they are there when someone goes to choose
    }
}

/// By itself, because the sheet is as tall as this.
struct BotPageContent: View {
    let conversation: Conversation
    /// The example's. Of a real bot only what is known is here.
    let facts: BotFacts?
    var isExample = false
    var besides: [Beside] = []
    var own: OwnBot?
    var models: Wire.Models?
    let close: () -> Void
    var go: (BotPlace) -> Void = { _ in }
    let press: () -> Void

    var body: some View {
        let bot = conversation.bot
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Avatar(bot: bot, size: 72, activity: conversation.activity, awake: true, moves: true)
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
            if isExample, let facts { rows(bot, facts) } else {
                let tasks = besides.filter(\.isTask), going = tasks.count(where: \.goesOn)
                ListRow(title: .picture, sign: "photo", value: own?.hasPicture == true ? Text("Your own") : nil) { go(.picture) }
                ListRow(title: "Job and personality", sign: "text.quote", line: true) { go(.texts) }
                ListRow(title: .model, sign: "cpu", value: name(own?.model) ?? Text("Choose one"), line: true) { go(.model) }
                ListRow(title: "Model for tasks", sign: "hammer", value: name(own?.taskModel) ?? Text("The chat’s"), line: true) { go(.taskModel) }
                Color.clear.frame(height: 20)
                ListRow(title: "What it remembers", sign: "bookmark") { go(.memories) }
                ListRow(title: .tasks, sign: "checklist", value: going > 0 ? Text("\(going) going on") : nil, line: true) { go(.tasks) }
                ListRow(title: .sessions, sign: "bubble.left.and.bubble.right", line: true) { go(.sessions) }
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

    private func name(_ choice: ModelChoice?) -> Text? { choice.map { Text(verbatim: models?.name(of: $0) ?? $0.model) } }

    private func count(_ number: Int) -> Text { number == 0 ? Text("None yet") : Text(number, format: .number) }
}
