import SwiftUI

/// What came of scheduled tasks. Each is the conversation in which it was done, so opening it reads it, and writing there goes on with it.
struct InboxPage: View {
    let model: AppModel
    let schedules: Schedules
    let open: (String) -> Void
    let go: (PlanPlace) -> Void
    /// Where each was when they saw it first.
    @State private var seen: [String] = []
    @State private var trying = Trying()

    private var all: [Came] {
        let by = Dictionary(schedules.came.map { ($0.id, $0) }) { first, _ in first }
        return Came.order(schedules.came.map(\.id), seen: seen).compactMap { by[$0] }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if schedules.inbox == nil { NotYet(problem: schedules.problem, isOffline: model.household.isOffline, again: schedules.refresh) } else if all.isEmpty {
                    Text("Nothing yet. A scheduled task has a bot do something at a time you set, and what comes of it is here.").aside().padding(.top, 10)
                    Quiet(title: "Add a scheduled task") { go(.add(isTask: true)) }
                }
                ForEach(all) { row($0) }
                if schedules.hasOlder {
                    if trying.isBusy { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 18) } else { Quiet(title: "Earlier ones") { trying.go { try await schedules.more() } } }
                }
                Trouble(why: trying.problem)
            }
            .padding(.horizontal, 24).padding(.bottom, 40)
        }
        .background(Color.page)
        .navigationTitle(Text(.inbox))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { schedules.refresh() }
        .onChange(of: schedules.came.map(\.id), initial: true) { _, now in seen = Came.order(now, seen: seen) }
    }

    private func row(_ came: Came) -> some View {
        Button { open(came.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                if let bot = model.conversation(came.it.bot)?.bot { Avatar(bot: bot, size: 36, activity: came.it.activity).accessibilityLabel(Text(verbatim: bot.name)) }
                CameText(came: came)
                if came.isNew { Sign(activity: .hasNews, size: 13).padding(.top, 4) }
            }
            .padding(.vertical, 11).frame(minHeight: 58).contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .combine)
    }
}

/// What came of one: its name, how it stands, and the first of what was said.
struct CameText: View {
    let came: Came

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if came.isNew { Text(verbatim: came.it.title).font(.fenir(.strong, 16)).foregroundStyle(Color.ink).accessibilityLabel(Text("New: \(came.it.title)")) } else { Text(verbatim: came.it.title).font(.fenir(.medium, 16)).foregroundStyle(Color.ink) }
            let state = came.it.state
            VStack(alignment: .leading, spacing: 3) {
                if !came.it.goesOn { Text(verbatim: TranscriptTime.of(came.at)).foregroundStyle(Color.quiet) }
                if state != nil, state != .done { Text(verbatim: came.it.inShort).foregroundStyle(state == .failed || state == .needsYou ? Color.broken : came.it.goesOn ? .working : .quiet) }
            }
            .font(.fenir(.medium, 14))
            if !came.said.isEmpty { Text(verbatim: came.said).font(.fenir(.text, 15)).foregroundStyle(came.isNew ? Color.ink : .quiet).lineLimit(3) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
