import SwiftUI

/// Which list of a bot's is open on its page.
enum BesideList: Hashable { case tasks, sessions }

/// A bot's tasks or sessions. What needs the person comes first.
struct BesidesPage: View {
    let model: AppModel
    /// The bot's own chat.
    let bot: String
    let list: BesideList
    let open: (String) -> Void
    @State private var words = ""
    /// Those that have the words, by what was asked for.
    @State private var found: [String]?
    @State private var hasMore = false
    @State private var isGetting = false
    @State private var problem: String?
    /// How often a new session was asked for.
    @State private var begins = 0

    private var all: [Beside] {
        let those = model.household.besides.filter { $0.bot == bot && $0.isTask == (list == .tasks) }
        let asked = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if asked.isEmpty { return those.filter { $0.state == .needsYou } + those.filter { $0.goesOn && $0.state != .needsYou } + those.filter { !$0.goesOn } }
        // What the phone knows shows at once. What the server finds, also in what was said, follows.
        let here = those.filter { $0.title.localizedStandardContains(asked) }
        return those.filter { it in here.contains(it) || found?.contains(it.id) == true }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if list == .sessions {
                    Button {
                        begins += 1
                    } label: {
                        Label("New session", systemImage: "plus").font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(Press())
                }
                ForEach(all) { it in
                    BesideRow(it: it) { open(it.id) }
                }
                if let problem {
                    Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken).padding(.vertical, 12)
                    Button("Try again") { get(more: false) }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44)
                } else if isGetting {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 18)
                } else if hasMore {
                    // It is there before someone gets to it.
                    Color.clear.frame(height: 1).onAppear { get(more: true) }
                } else if all.isEmpty {
                    Text(words.isEmpty ? list == .tasks ? "Long work that it does by itself is here. Ask it for something that takes a while." : "A session is a conversation of its own with this bot, beside its chat." : "Nothing has these words.")
                        .font(.fenir(.text, 16)).foregroundStyle(Color.quiet).padding(.vertical, 18)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(Color.raised)
        .navigationTitle(Text(list == .tasks ? .tasks : .sessions))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(Searched(words: $words, isOn: list == .tasks))
        .task(id: begins) {
            guard begins > 0 else { return }
            // It is made also if they leave this page, and then nothing takes them away from where they are.
            let making = Task { await model.begin(with: bot) }
            if let new = await making.value, !Task.isCancelled { open(new) }
        }
        .task(id: words) {
            // Not for each letter.
            if !words.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { get(more: false) }
        }
    }

    private func get(more: Bool) {
        guard let source = model.household.besidesSource, !(more && isGetting) else { return }
        let asked = words.trimmingCharacters(in: .whitespacesAndNewlines)
        isGetting = true
        problem = nil
        if !more { found = nil }
        Task {
            do {
                let isMore: Bool, ids: [String]
                switch list {
                case .tasks: (ids, isMore) = try await source.tasks(of: bot, words: asked, more: more)
                case .sessions: (ids, isMore) = ([], try await source.sessions(more: more))
                }
                // Someone wrote on meanwhile.
                guard asked == words.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                found = (more ? found ?? [] : []) + ids
                hasMore = isMore
            } catch {
                guard asked == words.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                problem = error.inWords
            }
            isGetting = false
        }
    }
}

private struct Searched: ViewModifier {
    @Binding var words: String
    let isOn: Bool
    func body(content: Content) -> some View {
        if isOn { content.searchable(text: $words, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text("Find a task")) } else { content }
    }
}

struct BesideRow: View {
    let it: Beside
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: it.title).font(.fenir(.strong, 16)).foregroundStyle(Color.ink).lineLimit(2)
                    HStack(spacing: 7) {
                        if it.activity != .rests { Sign(activity: it.activity, size: 13, tint: it.activity == .needsYou ? .broken : nil) }
                        Text(verbatim: it.inShort).font(.fenir(.medium, 14)).foregroundStyle(it.state == .needsYou ? Color.broken : it.goesOn ? .working : .quiet)
                    }
                    if !it.last.isEmpty { Text(verbatim: it.last).font(.fenir(.text, 15)).foregroundStyle(Color.quiet).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
            }
            .padding(.vertical, 11)
            .frame(minHeight: 58)
            .contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .combine)
    }
}

/// What a task or session is, and what can be done with it. It comes up from below, behind its name in the header.
struct BesidePage: View {
    let model: AppModel
    let conversation: Conversation
    let close: () -> Void
    @State private var title = ""
    @State private var isRenaming = false
    @State private var asksToDelete = false
    @State private var doing: BesideAct?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            if let it = conversation.beside {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: it.title).font(.fenir(.display, 24)).foregroundStyle(Color.ink)
                            HStack(spacing: 7) {
                                if it.activity != .rests { Sign(activity: it.activity, size: 14) }
                                Text(verbatim: it.inShort).font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        Button(action: close) {
                            Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink).frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .buttonStyle(Press())
                        .accessibilityLabel(Text(.close))
                        .padding(.trailing, -12)
                    }
                    if let why = it.why { Text(verbatim: why).font(.fenir(.text, 16)).foregroundStyle(Color.ink).padding(.top, 12) }
                    if let goal = it.goal, !goal.isEmpty {
                        Text("What it is to do").font(.fenir(.strong, 15)).foregroundStyle(Color.quiet).padding(.top, 20).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                        Text(verbatim: Written.plain(goal)).font(.fenir(.text, 16)).foregroundStyle(Color.ink).textSelection(.enabled)
                    }
                    if let used = it.used, used > 0 {
                        Text(it.most.map { "It has used \(used.formatted(.number.notation(.compactName))) of \($0.formatted(.number.notation(.compactName))) tokens." } ?? "It has used \(used.formatted(.number.notation(.compactName))) tokens.")
                            .font(.fenir(.text, 15)).foregroundStyle(Color.quiet).padding(.top, 14)
                    }
                    if let problem { Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken).padding(.top, 14) }
                    Color.clear.frame(height: 16)
                    switch it.waitsFor {
                    case .others: ListRow(title: "Go on without the others", sign: "forward.end", leads: false) { act(.goWithout) }
                    case .answer: ListRow(title: "End it with what it has", sign: "forward.end", leads: false) { act(.goWithout) }
                    case .toBegin: ListRow(title: "Begin now", sign: "play", leads: false) { act(.goWithout) }
                    case .tokens:
                        ListRow(title: "Allow more tokens", sign: "plus", leads: false) { act(.allowMore) }
                        ListRow(title: "Take the limit away", sign: "infinity", line: true, leads: false) { act(.noLimit) }
                    case nil: EmptyView()
                    }
                    if it.goesOn { ListRow(title: "Stop the task", sign: "stop.fill", line: it.waitsFor != nil, leads: false) { act(.stop) } }
                    ListRow(title: .rename, sign: "pencil", line: it.goesOn || it.waitsFor != nil, leads: false) {
                        title = it.title
                        isRenaming = true
                    }
                    ClearFiles(conversation: conversation, line: true)
                    ListRow(title: .delete, sign: "trash", line: true, leads: false) { asksToDelete = true }
                }
                .padding(.horizontal, 24)
                .padding(.top, 30)
                .padding(.bottom, 20)
                .disabled(doing != nil)
                .opacity(doing == nil ? 1 : 0.6)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .alert(Text(.rename), isPresented: $isRenaming) {
            TextField(String(localized: .titleOf), text: $title)
            Button(.save) { if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { act(.rename(title)) } }
            Button(.cancelRename, role: .cancel) {}
        }
        .confirmationDialog("Delete this for good?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button(.delete, role: .destructive) { act(.delete) }
        } message: {
            Text("All that was said in it goes, and so do files that no other chat has. What the bot remembers from it stays.")
        }
    }

    private func act(_ act: BesideAct) {
        guard doing == nil, let source = model.household.besidesSource else { return }
        doing = act
        problem = nil
        Task {
            do {
                try await source.act(act, on: conversation.id)
                if act == .delete { close() }
            } catch { problem = error.inWords }
            doing = nil
        }
    }
}
