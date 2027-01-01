import SwiftUI

/// Who can answer the person: their plans, keys and addresses, and what others here share with them.
struct ModelAccountsPage: View {
    let model: AppModel
    let go: (SettingsPlace) -> Void
    @State private var problem: String?
    @State private var turning = Trying()

    private var all: Providers? { model.household.providers }

    var body: some View {
        SettingsPage(title: "Model accounts") {
            if let all, let accounts = all.accounts, let chatgpt = all.chatgpt, let claude = all.claude {
                let none = accounts.isEmpty && !chatgpt.signedIn && !claude.signedIn
                Text(none ? "None of your own yet. Add one, and your bots can answer with it." : "Who can answer you.").aside().padding(.bottom, 8)
                if chatgpt.signedIn { line("ChatGPT plan", chatgpt.allowed ? Text("Only for your own chats") : Text("Plans of your own are turned off here"), why("chatgpt")) { go(.chatgpt) } }
                if claude.signedIn { line("Claude plan", claude.on ? Text("Only for your own chats") : Text("Claude plans are turned off here"), why("claude")) { go(.claude) } }
                ForEach(accounts) { one in line(one.name, about(one), one.pending.map { String(localized: "The new key, ending in \($0.key): \($0.why)") } ?? why(one.id)) { go(.account(one.id)) } }
                shared
                Text("Add a model account").modifier(ListHead())
                if chatgpt.allowed, !chatgpt.signedIn { line("ChatGPT plan", Text("The plan you already pay for")) { go(.chatgpt) } }
                if claude.on, !claude.signedIn { line("Claude plan", Text("The plan you already pay for, through Claude Code on Fenir’s computer")) { go(.claude) } }
                ForEach(Provider.allCases, id: \.self) { one in line(one.name, one == .openrouter ? Text("One API key for many models") : Text("With an API key")) { go(.addKey(one)) } }
                if all.isOwner {
                    line(String(localized: "An address of your own"), Text("A model at home, or any service that works like OpenAI’s or Anthropic’s")) { go(.addAddress) }
                    Text("Plans that people pay for themselves").modifier(ListHead())
                    Turn(title: "People here may use their own ChatGPT plan", more: Text(verbatim: chatgpt.note), isOn: chatgpt.others, isBusy: turning.isBusy) { on in turning.go { try await all.letOthersUseChatGPT(on) } }
                    Turn(title: "People here may use their own Claude plan", more: Text(verbatim: claude.note), isOn: claude.on, isBusy: turning.isBusy) { on in turning.go { try await all.letPeopleUseClaude(on) } }
                    Trouble(why: turning.problem)
                }
            } else if let problem {
                Trouble(why: problem)
                Quiet(title: "Try again") { Task { await load() } }
            } else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24) }
        }
        .task(id: model.household.changes["models"]) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            try await all?.load()
            problem = nil
        } catch { if all?.accounts == nil, !Task.isCancelled { problem = error.inWords } }
        try? await model.household.caring?.loadModels()
    }

    private func why(_ id: String) -> String? { model.household.models?.problems.first { $0.account == id }?.why }

    private func about(_ one: Wire.ModelAccount) -> Text {
        if let address = one.address { return Text(verbatim: address) }
        if one.share != nil { return Text("Everyone here can use it") }
        return if let key = one.key, !key.isEmpty { Text("Your key, ending \(key)") } else { Text("With your key") }
    }

    /// What others here let this person use.
    @ViewBuilder private var shared: some View {
        let theirs = Dictionary(grouping: model.household.models?.models.filter { $0.from != nil } ?? [], by: \.ref.account).sorted { $0.key < $1.key }
        if !theirs.isEmpty {
            Text("Shared with you").modifier(ListHead())
            ForEach(theirs, id: \.key) { _, models in
                if let first = models.first, let from = first.from { line(first.accountName, Text("From \(from). Models: \(models.count)")) }
            }
        }
    }

    private func line(_ name: String, _ more: Text, _ why: String? = nil, press: (() -> Void)? = nil) -> some View {
        Button { press?() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                    more.font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                    if let why { Text(verbatim: why).font(.fenir(.medium, 14)).foregroundStyle(Color.broken) }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if press != nil { Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet) }
            }
            .padding(.vertical, 8).frame(minHeight: 56).contentShape(.rect)
        }
        .buttonStyle(Press()).disabled(press == nil)
        .accessibilityElement(children: .combine)
    }
}

private let notKnown = String(localized: "No answer came, so it isn’t known whether that worked. You can try again: nothing is added twice.")

/// A key at a provider, for the first time.
struct AddKeyPage: View {
    let model: AppModel
    let provider: Provider
    @State private var key = ""
    @State private var adding = Providers.Adding()
    @State private var trying = Trying()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage(title: "Add a model account") {
            Text(verbatim: provider.name).font(.fenir(.display, 28)).tracking(-0.5).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Text("It goes to your Fenir and is kept there, not on this phone.").aside().padding(.top, 4)
            Entry(title: "API key", text: $key, isSecret: true, go: add).disabled(trying.isBusy)
            Trouble(why: trying.problem)
            Go(title: "Try this key", busy: "Trying it at \(provider.name)", trying: trying, isOff: key.isEmpty, press: add)
        }
        .navigationBarBackButtonHidden(trying.isBusy)
    }

    private func add() {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let all = model.household.providers else { return }
        trying.go(unsure: notKnown) {
            var adding = adding
            defer { self.adding = adding } // also when no answer came
            _ = try await all.add(["kind": .text("key"), "provider": .text(provider.rawValue), "key": .text(key)], &adding)
            dismiss()
        }
    }
}

/// An address with models, new or changed. Then only what differs is sent.
struct AddressForm: View {
    let all: Providers
    /// As it was when this opened.
    let was: Wire.ModelAccount?
    @State private var address: String
    @State private var style: String
    @State private var key = ""
    @State private var isBare = false
    @State private var name: String
    @State private var models: String
    @State private var adding = Providers.Adding()
    @State private var trying = Trying()
    @Environment(\.dismiss) private var dismiss

    init(all: Providers, was: Wire.ModelAccount? = nil) {
        (self.all, self.was) = (all, was)
        _address = State(initialValue: was?.address ?? "")
        _style = State(initialValue: was?.provider == "anthropic" ? "anthropic" : "openai")
        _name = State(initialValue: was?.name ?? "")
        _models = State(initialValue: was?.models?.joined(separator: ", ") ?? "")
    }

    private var called: String { URL(string: address.trimmingCharacters(in: .whitespaces))?.host() ?? String(localized: "Home server") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Entry(title: "Address of the server", text: $address, prompt: "http://homeserver:11434", kind: .URL)
            Text("How it talks").font(.fenir(.medium, 15)).foregroundStyle(Color.quiet).padding(.top, 16).padding(.bottom, 6)
            Picker("How it talks", selection: $style) {
                Text("Like OpenAI’s").tag("openai")
                Text("Like Anthropic’s").tag("anthropic")
            }
            .pickerStyle(.segmented)
            Entry(title: was?.key == nil ? "Key, if it needs one" : "Key, if it’s a new one", text: $key, isSecret: true).disabled(isBare)
            if was?.key != nil { Toggle(isOn: $isBare) { Text("Use it without a key").font(.fenir(.text, 16)).foregroundStyle(Color.ink) }.tint(.turn).padding(.trailing, 2).padding(.top, 10) }
            Entry(title: "What to call it", text: $name, prompt: called, kind: .default)
            Entry(title: "Its models, if it has no list of its own", text: $models, prompt: "qwen3:32b, gemma3")
            Trouble(why: trying.problem)
            Go(title: was == nil ? "Try this address" : "Try and save", busy: "Trying it", trying: trying, isOff: address.trimmingCharacters(in: .whitespaces).isEmpty, press: save)
        }
        .navigationBarBackButtonHidden(trying.isBusy)
    }

    private func save() {
        let typed = models.split { $0 == "," || $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let name = name.trimmingCharacters(in: .whitespaces), address = address.trimmingCharacters(in: .whitespaces), key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: JSON] = ["address": .text(address), "provider": .text(style), "name": .text(name.isEmpty ? called : name)]
        if isBare { body["key"] = .null } else if !key.isEmpty { body["key"] = .text(key) }
        if let was {
            if address == was.address { body["address"] = nil }
            if style == was.provider { body["provider"] = nil }
            if body["name"] == .text(was.name) { body["name"] = nil }
            if typed != was.models ?? [] { body["models"] = typed.isEmpty ? .null : .list(typed) }
        } else if !typed.isEmpty { body["models"] = .list(typed) }
        trying.go(unsure: notKnown) {
            var adding = adding
            defer { self.adding = adding } // also when no answer came
            if let was { try await all.change(was.id, body) } else { _ = try await all.add(body.merging(["kind": .text("address")]) { $1 }, &adding) }
            dismiss()
        }
    }
}

struct AddAddressPage: View {
    let model: AppModel
    var body: some View {
        SettingsPage(title: "An address of your own") {
            Text("A model at home, or any service that works like OpenAI’s or Anthropic’s").aside()
            if let all = model.household.providers { AddressForm(all: all) }
        }
    }
}

/// One of the person's own: a new key, who else may use it, and taking it away.
struct AccountPage: View {
    let model: AppModel
    let id: String
    @State private var key = ""
    @State private var trying = Trying()
    @State private var sharing = Trying()
    @State private var removing = Trying()
    @State private var asksToRemove = false
    @State private var saved = 0
    @Environment(\.dismiss) private var dismiss

    private var all: Providers? { model.household.providers }

    var body: some View {
        let one = all?.accounts?.first { $0.id == id }
        SettingsPage(title: one.map { "\($0.name)" } ?? "Model account") {
            if let all, let one {
                if let pending = one.pending { waits(pending, hasOld: one.key != nil) }
                if one.kind == "address" { AddressForm(all: all, was: one) } else {
                    Entry(title: "New key", text: $key, isSecret: true, go: change).disabled(trying.isBusy)
                    if let old = one.key { (old.isEmpty ? Text("Until the new one works, the old one stays in use.") : Text("Until the new one works, the one ending \(old) stays in use.")).aside().padding(.top, 8) }
                    Trouble(why: trying.problem)
                    Go(title: "Try this key", busy: "Trying it at \(one.name)", trying: trying, isOff: key.isEmpty, press: change)
                }
                if all.isOwner { share(all, one) }
                Quiet(title: "Remove \(one.name)") { asksToRemove = true }.padding(.top, 22).disabled(removing.isBusy)
                    .confirmationDialog("Remove \(one.name)?", isPresented: $asksToRemove, titleVisibility: .visible) {
                        Button("Remove it", role: .destructive) {
                            removing.go(unsure: String(localized: "No answer came, so it isn’t known whether it’s gone.")) {
                                try await all.remove(id)
                                dismiss()
                            }
                        }
                    } message: { if one.share == nil { Text("Answers being written with it stop. Your chats stay.") } else { Text("Answers being written with it stop, for everyone here. All chats stay.") } }
                Trouble(why: removing.problem)
            } else { Text("This account isn’t here any more.").aside() }
        }
        .sensoryFeedback(.success, trigger: saved)
    }

    @ViewBuilder private func waits(_ pending: Wire.ModelAccount.Pending, hasOld: Bool) -> some View {
        Text("The new key, ending in \(pending.key)").font(.fenir(.strong, 17)).foregroundStyle(Color.ink).padding(.top, 4).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
        Text(verbatim: pending.why).font(.fenir(.medium, 15)).foregroundStyle(Color.broken).fixedSize(horizontal: false, vertical: true)
        if let again = pending.again {
            Text("Fenir tries your new key again at \(Date(timeIntervalSince1970: Double(again) / 1000).formatted(date: .omitted, time: .shortened)).").aside().padding(.top, 4)
        }
        if hasOld { Quiet(title: pending.again == nil ? "Fine, keep the old one" : "Stop trying the new one") { trying.go { try await all?.change(id, ["pending": .null]) } } }
    }

    private func change() {
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, let all else { return }
        trying.go(unsure: notKnown) {
            try await all.change(id, ["key": .text(typed)])
            key = ""
            saved += 1
        }
    }

    @ViewBuilder private func share(_ all: Providers, _ one: Wire.ModelAccount) -> some View {
        Turn(title: "Let everyone here use it", more: one.kind == "address" ? Text("You see how much each person uses. Fenir doesn’t show you what they write, but whoever runs the address gets it.") : Text("You see how much each person uses, and not what they write."), isOn: one.share != nil, isBusy: sharing.isBusy) { on in
            sharing.go { try await all.share(id, ["on": .yes(on)]) }
        }
        .padding(.top, 14)
        if let share = one.share {
            let isFaster = model.household.models?.models.contains { $0.ref.account == id && $0.fast != nil } == true
            if isFaster || share.fast == true {
                Turn(title: "Let others use fast mode", more: Text("Their answers come quicker, and cost you more."), isOn: share.fast == true, isBusy: sharing.isBusy) { on in
                    sharing.go { try await all.share(id, ["fast": .yes(on)]) }
                }
            }
            Text("Limits for each person are in Fenir’s web app.").aside()
        }
        Trouble(why: sharing.problem)
    }
}

/// A person's own ChatGPT plan. OpenAI's page opens over the app, and the app itself is where it leads back to.
struct ChatGPTPage: View {
    let model: AppModel
    @State private var trying = Trying()
    @State private var page: Outside.Page?
    /// It was open, and nothing came back from it.
    @State private var begun = false
    @State private var address = ""
    @State private var place = LandingPlace()
    @Environment(\.scenePhase) private var phase
    @State private var landing: Landing?

    private var all: Providers? { model.household.providers }

    var body: some View {
        SettingsPage(title: "ChatGPT plan") {
            if all?.chatgpt?.signedIn == true {
                Text("You’re signed in. Only your own chats can use it.").aside()
                SigningOut(model: model, name: "ChatGPT") { try await all?.signOutOfChatGPT() }
            } else {
                Text("OpenAI’s own page opens for this. Fenir never sees your password.").aside()
                Trouble(why: trying.problem)
                Go(title: begun ? "Start again" : "Sign in at OpenAI", busy: begun ? "Finishing the sign-in" : "Asking OpenAI", trying: trying, press: begin)
                if begun {
                    Text("If it ended on a page that can’t be reached, copy that page’s whole address and bring it here.").aside().padding(.top, 20)
                    Entry(title: "The address you ended up at", text: $address, prompt: "http://localhost:1455/…", kind: .URL) { finish(address) }
                    Quiet(title: "Finish with this address") { finish(address) }.disabled(address.isEmpty || trying.isBusy)
                }
            }
        }
        .sheet(item: $page) { Outside(page: $0).ignoresSafeArea() }
        // iOS closes what listens while the app is away, as when the person looks for a code.
        .onChange(of: phase) { _, now in if now == .active { listen() } }
        .onDisappear { place.close() }
        .task(id: model.household.changes["models"]) { if begun { _ = try? await all?.isInChatGPT() } }
        .onChange(of: all?.chatgpt?.signedIn) { _, isIn in
            guard isIn == true else { return }
            (page, landing, begun, address) = (nil, nil, false, "")
            place.close()
        }
    }

    private func begin() {
        guard let all else { return }
        trying.go {
            let url = try await all.beginChatGPT()
            landing = Landing(url)
            listen()
            begun = true
            page = Outside.Page(url: url)
        }
    }
    private func listen() {
        guard let landing else { return }
        place.open(landing) { finish($0) }
    }
    private func finish(_ address: String) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let all, !address.isEmpty else { return }
        page = nil
        trying.go { try await all.finishChatGPT(address) }
    }
}

/// A person's own Claude plan. Signing in happens in Claude Code on Fenir's computer. This shows what it says, as it says
/// it, and hands it what the person types.
struct ClaudePage: View {
    let model: AppModel
    @State private var says: Wire.ClaudeSays?
    @State private var line = ""
    @State private var trying = Trying()
    @State private var page: Outside.Page?

    private var all: Providers? { model.household.providers }
    /// Claude's page, as Claude Code names it.
    private var link: URL? {
        says?.said?.split(whereSeparator: \.isWhitespace).first { $0.hasPrefix("https://") }.flatMap { URL(string: String($0)) }
    }

    var body: some View {
        SettingsPage(title: "Claude plan") {
            if all?.claude?.signedIn == true {
                Text("You’re signed in, in Claude Code on Fenir’s computer. Only your own chats can use it.").aside()
                SigningOut(model: model, name: "Claude") { try await all?.signOutOfClaude() }
            } else if let says {
                if says.open == true {
                    Text("Open the page and sign in with your own plan. If it gives you a code, paste it below.").aside()
                    if let link { Quiet(title: "Open Claude’s page") { page = Outside.Page(url: link) } }
                }
                Text("What Claude Code says").modifier(ListHead())
                Text(verbatim: says.said ?? "").font(.fenir(.mono, 13)).foregroundStyle(Color.ink).textSelection(.enabled)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.raised, in: .rect(cornerRadius: 12)).environment(\.layoutDirection, .leftToRight)
                if says.open == true {
                    Entry(title: "Type to Claude Code", text: $line, go: tell).disabled(trying.isBusy)
                    Trouble(why: trying.problem)
                    Go(title: "Send it to Claude Code", busy: "Waiting for Claude Code", trying: trying, isOff: line.isEmpty, press: tell)
                    Quiet(title: "Start again", press: begin).disabled(trying.isBusy)
                } else {
                    Trouble(why: trying.problem)
                    Go(title: "Start again", busy: "Starting Claude Code", trying: trying, press: begin)
                }
            } else {
                Text("You sign in to Claude Code, Anthropic’s own program, which runs on Fenir’s computer. Claude’s own page opens for it, so Fenir never sees your password.").aside()
                Trouble(why: trying.problem)
                Go(title: "Start Claude Code’s sign-in", busy: "Starting Claude Code", trying: trying, press: begin)
            }
        }
        .sheet(item: $page) { Outside(page: $0).ignoresSafeArea() }
        .task(id: says?.id) { await follow() }
        .onChange(of: all?.claude?.signedIn) { _, isIn in if isIn == true { (page, says, line) = (nil, nil, "") } }
    }

    /// Claude Code can say more at any time, or end. What another device started is not this one's.
    private func follow() async {
        while let id = says?.id, says?.open == true {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if trying.isBusy { continue }
            if let now = try? await all?.whatClaudeSays(), now.id == id || now.signedIn == true, says?.id == id, now != says { says = now }
        }
    }
    private func begin() {
        guard let all else { return }
        trying.go { says = try await all.beginClaude() }
    }
    private func tell() {
        let typed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let all, let id = says?.id, !typed.isEmpty else { return }
        trying.go {
            let now = try await all.tellClaude(typed, id)
            line = ""
            says = now
        }
    }
}

private struct SigningOut: View {
    let model: AppModel
    let name: String
    /// Gives what the person has to know after it.
    let leave: @MainActor () async throws -> String?
    @State private var trying = Trying()
    @State private var asks = false

    var body: some View {
        Quiet(title: "Sign out of \(name)") { asks = true }.disabled(trying.isBusy).padding(.top, 12)
            .confirmationDialog("Sign out of \(name)?", isPresented: $asks, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { trying.go(unsure: String(localized: "No answer came, so it isn’t known whether you’re signed out.")) { if let note = try await leave() { model.household.tell(note) } } }
            } message: { Text("Answers being written with it stop. Your chats stay.") }
        Trouble(why: trying.problem)
    }
}
