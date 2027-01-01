import SwiftUI

/// What one bot remembers: to look through, to add to, to put right, and to have it forgotten.
struct MemoriesPage: View {
    private struct Gone: Equatable { var memory: Wire.Memory; var forget: String }
    private enum Write: Identifiable {
        case new, correct(Wire.Memory)
        var id: String { if case .correct(let it) = self { it.id } else { "" } }
    }

    let model: AppModel
    let bot: String
    @State private var words = ""
    /// Nil until they came for the first time.
    @State private var all: [Wire.Memory]?
    @State private var next: String?
    /// What `all` is for. An answer for anything else comes too late.
    @State private var turn = 0
    @State private var isGetting = false
    @State private var problem: String?
    @State private var writes: Write?
    @State private var forgets: Wire.Memory?
    @State private var gone: Gone?
    @State private var notices: Bool?

    private var caring: (any Caring)? { model.household.caring }
    private var own: OwnBot? { model.household.owns[bot] }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if words.isEmpty {
                    Text("What you told it, in any of its chats. None of your other bots see it, and nobody else does.").font(.fenir(.text, 15)).foregroundStyle(Color.quiet).padding(.vertical, 10)
                    Button { writes = .new } label: {
                        Label("Add something", systemImage: "plus").font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(Press())
                }
                if let all {
                    if all.isEmpty { Text(words.isEmpty ? "Nothing yet. Tell it in a chat what it should remember, or add it here." : "Nothing is about that.").font(.fenir(.text, 16)).foregroundStyle(Color.quiet).padding(.vertical, 14) }
                    ForEach(all) { row($0) }
                }
                if let problem {
                    Text(verbatim: problem).font(.fenir(.medium, 15)).foregroundStyle(Color.broken).padding(.vertical, 12)
                    Button("Try again") { get(more: false) }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44)
                } else if all == nil || isGetting { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 18) } else if next != nil { Color.clear.frame(height: 1).onAppear { get(more: true) } }
                if words.isEmpty, all != nil, next == nil, let own { noticing(own).padding(.top, 18) }
            }
            .padding(.horizontal, 24).padding(.bottom, 32)
        }
        .background(Color.raised)
        .navigationTitle(Text("What it remembers"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text("Find what it remembers"))
        .task(id: words) {
            if !words.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { get(more: false) }
        }
        .onChange(of: model.household.memoryChanges) { _, _ in get(more: false) }
        .sheet(item: $writes) { what in
            switch what {
            case .new: MemoryWords(title: "Add something", text: "") { text, id in
                _ = try await caring?.remember(text, id: id, for: bot)
                get(more: false)
            }
            case .correct(let it): MemoryWords(title: "What is right", text: it.text) { text, id in
                _ = try await caring?.correct(it.id, to: text, id: id, of: bot)
                get(more: false)
            }
            }
        }
        .sheet(item: $forgets) { it in
            Forgetting(model: model, bot: bot, memory: it) { answer in
                all?.removeAll { $0.id == it.id }
                get(more: false) // others that were from the same words can have gone with it
                guard let until = answer.until else { return }
                let now = Gone(memory: it, forget: answer.forget)
                gone = now
                Task {
                    try? await Task.sleep(for: .milliseconds(max(0, until - Live.now())))
                    if gone == now { gone = nil }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let gone {
                HStack(spacing: 12) {
                    Text("Forgotten: \(gone.memory.text)").font(.fenir(.text, 15)).foregroundStyle(Color.ink).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Button(.undo) {
                        run {
                            try await $0.undoForget(gone.forget, of: bot)
                            self.gone = nil
                        }
                    }
                    .font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 24).padding(.vertical, 6).background(Color.raisedMore)
            }
        }
    }

    private func row(_ it: Wire.Memory) -> some View {
        Menu {
            Button(.correct, systemImage: "pencil") { writes = .correct(it) }
            if let before = it.history.first { Button("Put back what it was before: \(before.text)", systemImage: "arrow.uturn.backward") { run { try await $0.putBack(it.id, of: bot) } } }
            Button(.forget, systemImage: "trash", role: .destructive) { forgets = it }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: it.text).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                Text(verbatim: Self.about(it)).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .accessibilityElement(children: .combine)
    }

    private static func about(_ it: Wire.Memory) -> String {
        let day = Date(timeIntervalSince1970: Double(it.created) / 1000).formatted(date: .abbreviated, time: .omitted)
        var all = [day]
        if let applies = it.applies { all.append(String(localized: "only for \(applies)")) }
        switch it.source?.kind {
        case nil: if it.basis == "noticed" { all.append(String(localized: "noticed by itself")) }
        case "page": all.append(String(localized: "from the page \(it.source?.name ?? "")"))
        case "file": all.append(String(localized: "from the file \(it.source?.name ?? "")"))
        default: all.append(String(localized: "not from you"))
        }
        return all.formatted(.list(type: .and, width: .narrow))
    }

    private func noticing(_ own: OwnBot) -> some View {
        Toggle(isOn: Binding { notices ?? own.notices } set: { on in
            notices = on
            run { try await $0.change(BotChange(notices: on), of: bot) } then: { notices = nil }
        }) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Also keep what it notices").font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                Text("It goes through what you wrote once you’ve stopped for a while, and keeps what will matter later. Without this, it only keeps what you ask it to.").font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
            }
        }
        .tint(.turn)
    }

    private func get(more: Bool) {
        guard let caring, !(more && isGetting) else { return }
        turn += 1
        let mine = turn, asked = words.trimmingCharacters(in: .whitespacesAndNewlines), have = more ? 0 : all?.count ?? 0
        isGetting = true
        problem = nil
        Task {
            do {
                var page = try await caring.memories(of: bot, words: asked, before: more ? next : nil)
                // As much as was here before, so that nobody is moved up.
                while asked.isEmpty, !more, let before = page.next, page.memories.count < have, mine == turn {
                    let older = try await caring.memories(of: bot, words: asked, before: before)
                    page = Wire.Memories(memories: page.memories + older.memories, next: older.next)
                }
                guard mine == turn else { return }
                let has = Set((more ? all ?? [] : []).map(\.id))
                all = (more ? all ?? [] : []) + page.memories.filter { !has.contains($0.id) }
                next = page.next
            } catch { if mine == turn { problem = error.inWords } }
            if mine == turn { isGetting = false }
        }
    }

    private func run(_ f: @escaping @MainActor (any Caring) async throws -> Void, then: @escaping () -> Void = {}) {
        guard let caring else { return }
        Task {
            do {
                try await f(caring)
                get(more: false)
            } catch { problem = error.inWords }
            then()
        }
    }
}

/// Words for a bot to remember. They stay here until Fenir has them.
private struct MemoryWords: View {
    let title: LocalizedStringResource
    @State var text: String
    let save: (String, String) async throws -> Void
    /// The same for each try, so that it is never saved twice.
    @State private var id = Live.newID()
    @State private var isSaving = false
    @State private var problem: String?
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    private var words: String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("I take my coffee without milk.", text: $text, axis: .vertical).lineLimit(3...).focused($isWriting).modifier(PlaceToWrite()).disabled(isSaving)
                    if let problem { Text(verbatim: problem).font(.fenir(.medium, 15)).foregroundStyle(Color.broken) }
                }
                .padding(24)
            }
            .background(Color.raised)
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(.cancel) { dismiss() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) { if isSaving { ProgressView() } else { Button(.save, action: go).disabled(words.isEmpty) } }
            }
        }
        .tint(.turn)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isSaving || problem != nil)
        .onAppear { isWriting = true }
    }

    private func go() {
        isSaving = true
        problem = nil
        Task {
            do {
                try await save(words, id)
                dismiss()
            } catch { problem = error.inWords }
            isSaving = false
        }
    }
}

/// Before something is forgotten: where else the bot has it from, and what stays as it is.
private struct Forgetting: View {
    let model: AppModel
    let bot: String
    let memory: Wire.Memory
    let done: (Wire.Forgotten) -> Void
    @State private var found: Wire.ForgetPlaces?
    /// The places that aren't about it.
    @State private var keeps: Set<Int> = []
    /// What was asked for when no answer came. It may be gone already, so only the same is asked again.
    @State private var sent: [Wire.ForgetPlaces.Place]?
    @State private var isBusy = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Forget this?").font(.fenir(.display, 24)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Text(verbatim: memory.text).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                if let found {
                    if !found.places.isEmpty {
                        Text("Other places say this too. It won’t read what is on here any more, and you still see all of it. Turn off what isn’t about this.").font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                        ForEach(Array(found.places.enumerated()), id: \.offset) { at, place in
                            Toggle(isOn: Binding { !keeps.contains(at) } set: { if $0 { keeps.remove(at) } else { keeps.insert(at) } }) { Text(verbatim: place.text).font(.fenir(.text, 16)).foregroundStyle(Color.ink) }
                                .tint(.turn).disabled(isBusy || sent != nil)
                        }
                        Text("What says it in completely different words can be missed.").font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                    }
                    ForEach(found.texts, id: \.self) { stays(Self.stays($0)) }
                    ForEach(found.files, id: \.id) { stays(String(localized: "The file \($0.name) says this too, and stays as it is.")) }
                } else if problem == nil { ProgressView().frame(maxWidth: .infinity) }
                if let problem { Text(verbatim: problem).font(.fenir(.medium, 15)).foregroundStyle(Color.broken) }
                HStack(spacing: 10) {
                    Button(role: .destructive, action: go) { Text(found == nil ? LocalizedStringResource("Try again") : .forget).font(.fenir(.strong, 16)).frame(maxWidth: .infinity, minHeight: 48) }
                        .foregroundStyle(Color.page).background(Color.turn, in: .rect(cornerRadius: 14)).disabled(isBusy || found == nil && problem == nil)
                    Button { dismiss() } label: { Text("Keep it").font(.fenir(.strong, 16)).frame(maxWidth: .infinity, minHeight: 48) }
                        .foregroundStyle(Color.ink).background(Color.raisedMore, in: .rect(cornerRadius: 14)).disabled(isBusy || sent != nil)
                }
                .buttonStyle(Press())
                .opacity(isBusy ? 0.6 : 1)
                .padding(.top, 6)
            }
            .padding(24)
        }
        .background(Color.raised)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isBusy)
        .task { await look() }
    }

    private func stays(_ text: String) -> some View { Text(verbatim: text).font(.fenir(.text, 15)).foregroundStyle(Color.ink) }

    private static func stays(_ place: String) -> String {
        switch place {
        case "profile": String(localized: "You also wrote it about yourself. That stays as it is, so the bot still reads it there until you change it.")
        case "personality": String(localized: "You also wrote it in how the bot is. That stays as it is, so it still reads it there until you change it.")
        case "instructions": String(localized: "You also wrote it in what the bot is for. That stays as it is, so it still reads it there until you change it.")
        default: String(localized: "You also wrote it somewhere else. That stays as it is.")
        }
    }

    private func look() async {
        problem = nil
        do { found = try await model.household.caring?.places(of: memory.id, of: bot) } catch { problem = error.inWords }
    }

    private func go() {
        guard let caring = model.household.caring else { return }
        guard let found else {
            Task { await look() }
            return
        }
        let keep = sent ?? found.places.enumerated().filter { keeps.contains($0.offset) }.map(\.element)
        isBusy = true
        problem = nil
        Task {
            do {
                let answer = try await caring.forget(memory.id, keep: keep, of: bot)
                done(answer)
                dismiss()
            } catch is NoAnswer {
                sent = keep
                problem = String(localized: "No answer came, so it may be forgotten already. Try again to be sure.")
            } catch {
                sent = nil
                problem = error.inWords
            }
            isBusy = false
        }
    }
}
