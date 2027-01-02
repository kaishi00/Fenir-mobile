import SwiftUI

/// The person's bots, to be dragged into another order. All of their devices show them that way.
struct BotOrderPage: View {
    let model: AppModel
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(model.conversations) { talk in
                    HStack(spacing: 14) {
                        Avatar(bot: talk.bot, size: 40, activity: .rests)
                        Text(verbatim: talk.bot.name).font(.fenir(.strong, 17)).foregroundStyle(Color.ink)
                    }
                    .frame(minHeight: 52)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.raised)
                }
                // The system's own, which VoiceOver can use too.
                .onMove(perform: move)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Drag one by its handle. Your other devices show them in this order too, and a new bot comes last.").font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                    if let problem { Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken) }
                }
                .padding(.top, 6)
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(Color.page)
        .navigationTitle(Text("Order of your bots"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func move(_ from: IndexSet, to: Int) {
        guard let caring = model.household.caring else { return }
        var chats = model.conversations.map(\.id)
        chats.move(fromOffsets: from, toOffset: to)
        guard chats != model.conversations.map(\.id) else { return }
        problem = nil
        Task { do { try await caring.order(chats) } catch is CancellationError {} catch { problem = error.inWords } }
    }
}
