import SwiftUI

/// Commands under the answer that they ran for: what goes on, with its button to stop it, and what didn't simply end.
struct RanCards: View {
    let below: RanBelow
    var act: (RowAction) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if below.more > 0 {
                Button { act(.commands(nil)) } label: {
                    HStack(spacing: 10) {
                        Text("\(below.more) more commands").font(.fenir(.strong, 16)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
                        Leads()
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityElement(children: .combine)
            }
            ForEach(below.shown) { it in
                HStack(spacing: 10) {
                    Button { act(.commands(it.id)) } label: { RanLine(it: it) }.buttonStyle(Press()).accessibilityElement(children: .combine).accessibilityHint("Shows all of it")
                    if it.canStop { StopCommand(it: it) { act(.stopCommand(it.id)) } }
                }
                if let problem = it.problem { Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken).padding(.bottom, 10) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 15)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: .rect(cornerRadius: 18))
    }
}

private struct Leads: View {
    var body: some View { Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet) }
}

/// The command in one line, and under it how it went.
struct RanLine: View {
    let it: Ran
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                // A command is read from the left everywhere.
                Text(verbatim: it.short).font(it.text == nil ? .fenir(.text, 15) : .fenir(.mono, 14)).foregroundStyle(Color.ink).lineLimit(1)
                    .environment(\.layoutDirection, it.text == nil ? direction : .leftToRight)
                Text(verbatim: it.words).font(.fenir(.medium, 14)).foregroundStyle(it.state == .running ? Color.working : .quiet)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Leads()
        }
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .contentShape(.rect)
    }
}

/// Ends a command that goes on. On a computer that is away, the person can stop waiting for it to say so.
struct StopCommand: View {
    let it: Ran
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            Group { if it.isStopping { Text("Stop waiting") } else { Text(it.isAsked ? .stoppingCommand : .stopCommand) } }
                .font(.fenir(.strong, 15)).foregroundStyle(it.isAsked ? Color.quiet : .ink)
                .padding(.horizontal, 14).frame(minHeight: 36).background(Color.raisedMore, in: .capsule)
                .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(Press())
        .disabled(it.isAsked)
        .accessibilityLabel(it.isStopping ? Text("Stop waiting for \(it.short)") : Text("Stop \(it.short)"))
    }
}

/// All the commands of one answer, and each with all there is to know of it. It comes up from below.
struct RanPage: View {
    let model: AppModel
    let conversation: Conversation
    let message: String
    let close: () -> Void
    @State private var path: [String]

    init(model: AppModel, conversation: Conversation, message: String, command: String?, close: @escaping () -> Void) {
        (self.model, self.conversation, self.message, self.close) = (model, conversation, message, close)
        _path = State(initialValue: command.map { [$0] } ?? [])
    }

    private var all: [Ran] { conversation.commands[message] ?? [] }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(all) { it in
                        HStack(spacing: 10) {
                            Button { path = [it.id] } label: { RanLine(it: it) }.buttonStyle(Press()).accessibilityElement(children: .combine)
                            if it.canStop { StopCommand(it: it) { conversation.stop(command: it.id, of: message) } }
                        }
                        if let problem = it.problem { Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken).padding(.bottom, 10) }
                    }
                    if all.isEmpty { Text("These commands aren’t here any more.").font(.fenir(.text, 16)).foregroundStyle(Color.quiet).padding(.vertical, 18) }
                    ClearFiles(conversation: conversation).padding(.top, 20)
                }
                .padding(.horizontal, 24).padding(.bottom, 32)
            }
            .background(Color.raised)
            .navigationTitle(Text(.commands))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { closing }
            .navigationDestination(for: String.self) { id in
                RanDetail(model: model, conversation: conversation, message: message, it: all.first { $0.id == id }).toolbar { closing }
            }
        }
        .tint(.turn)
    }

    private var closing: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { Button(action: close) { Image(systemName: "xmark") }.accessibilityLabel(Text(.close)) }
    }
}

private struct RanDetail: View {
    let model: AppModel
    let conversation: Conversation
    let message: String
    let it: Ran?
    @State private var getting: Task<Void, Never>?
    private var isGetting: Bool { getting != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let it {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: it.words).font(.fenir(.display, 21)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                        if it.canStop { StopCommand(it: it) { conversation.stop(command: it.id, of: message) } }
                    }
                    if let problem = it.problem { Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken) }
                    if let why = it.why { Text(verbatim: why).font(.fenir(.text, 16)).foregroundStyle(Color.ink) }
                    if let text = it.text { Block(title: "The command", text: text) } else { Text(verbatim: it.short).font(.fenir(.text, 16)).foregroundStyle(Color.quiet) }
                    if let could = it.could { Text(verbatim: could).font(.fenir(.text, 15)).foregroundStyle(Color.quiet) }
                    if let printed = it.printed { Block(title: "What it printed", text: printed, gap: it.gap, pieces: it.gap == nil ? nil : it.output.map { [$0.head, $0.tail] }) } else if let silence = it.silence {
                        Text(verbatim: silence).font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                    }
                    if it.rest == .saved {
                        ListRow(title: isGetting ? "Getting all of it" : "Open the whole output", sign: "doc.text", leads: !isGetting) { open(it) }
                    }
                } else { Text("This command isn’t here any more.").font(.fenir(.text, 16)).foregroundStyle(Color.quiet) }
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.raised)
        .navigationTitle(Text("One command"))
        // Whoever went on meanwhile doesn't get it in front of something else.
        .onDisappear { getting?.cancel() }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func open(_ it: Ran) {
        guard !isGetting else { return }
        getting = Task {
            await model.look(atOutputOf: it.id, of: conversation)
            getting = nil
        }
    }
}

/// A command, or what one printed: its lines as they are, to be read sideways where they are long, and copied.
private struct Block: View {
    let title: LocalizedStringResource
    /// All of it, as it is copied.
    let text: String
    /// A sentence between its two pieces, which is read where it stands, however long the lines are.
    var gap: String?
    var pieces: [String]?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.fenir(.strong, 15)).foregroundStyle(Color.quiet).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    Copied.put(text)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 14)).foregroundStyle(Color.quiet)
                        .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityLabel(Text("Copy this text"))
            }
            .padding(.leading, 14)
            if let gap, let pieces {
                if let head = pieces.first, !head.isEmpty { lines(head) }
                Text(verbatim: gap).font(.fenir(.text, 15)).foregroundStyle(Color.quiet).padding(.horizontal, 14).padding(.bottom, 14)
                if let tail = pieces.last, !tail.isEmpty { lines(tail) }
            } else { lines(text) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raisedMore, in: .rect(cornerRadius: 16))
    }

    private func lines(_ text: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: text.isEmpty ? " " : text).font(.fenir(.mono, 14)).foregroundStyle(Color.ink).lineSpacing(3)
                .textSelection(.enabled).fixedSize().padding(.horizontal, 14).padding(.bottom, 14)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// What a chat's commands left on the computer they ran on can go without the chat. Nothing shows where there is nothing.
struct ClearFiles: View {
    let conversation: Conversation
    var line = false
    @State private var has = false
    @State private var asks = false
    @State private var isClearing = false
    @State private var isClear = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if has {
                ListRow(title: isClearing ? "Clearing the files" : "Clear the files of its commands", sign: "eraser", line: line, leads: false) { if !isClearing { asks = true } }
                if let problem { Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken) } else if isClear {
                    Text("They are cleared.").font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                }
            }
        }
        // One can run while this is open, and the connection can come back.
        .task(id: [conversation.commands.values.reduce(0) { $0 + $1.count }, conversation.isOffline ? 1 : 0]) { if !has { has = (try? await conversation.hasRun()) ?? false } }
        .confirmationDialog("Clear the files of its commands?", isPresented: $asks, titleVisibility: .visible) {
            Button("Clear the files", role: .destructive, action: clear)
        } message: {
            if conversation.beside?.isTask == true { Text("All that is in the folder of this task’s commands goes, and can’t be brought back. The task stays, and so do its files and its changes to a repository.") } else {
                Text("All that is in the folder of this chat’s commands goes, and can’t be brought back. The chat and its files stay, and so does what its tasks’ commands made.")
            }
        }
    }

    private func clear() {
        guard !isClearing else { return }
        (isClearing, isClear, problem) = (true, false, nil)
        Task {
            do {
                try await conversation.clearFiles()
                isClear = true
                UIAccessibility.post(notification: .announcement, argument: String(localized: "They are cleared."))
            } catch let no as Refused { problem = no.why } catch {
                problem = String(localized: "Fenir can’t be reached. Whether they are cleared isn’t known. If you clear them again, what came since goes too.")
            }
            isClearing = false
        }
    }
}
