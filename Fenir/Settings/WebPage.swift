import SwiftUI

/// How bots use the web. Everyone sees whether they may search it and how often theirs did. The owner sets it for everyone.
struct WebPage: View {
    let model: AppModel
    let go: (WebService) -> Void
    @State private var problem: String?
    @State private var turning = Trying()
    @State private var people: [Wire.Someone] = []
    @State private var limits = false
    @State private var adds = false
    @State private var networks = Trying()

    private var all: Providers? { model.household.providers }

    var body: some View {
        SettingsPage(title: "Web search") {
            if let all, let web = all.web {
                if web.owner != nil {
                    Turn(title: "Bots may search the web", more: Text(verbatim: Self.who(web)), isOn: web.on, isBusy: turning.isBusy) { on in turning.go { try await all.changeWeb(["on": .yes(on)]) } }
                    if turning.isBusy { Text("Trying one search first").aside() }
                    Trouble(why: turning.problem)
                } else {
                    Text(web.on ? "Your bots may search the web." : "Searching the web is turned off here. Whoever looks after this Fenir can turn it on.").font(.fenir(.medium, 17)).foregroundStyle(Color.ink)
                    if web.on { Text(verbatim: Self.who(web)).aside().padding(.top, 4) }
                }
                Text("Whether this is on or not, a bot can open a page whose address you give it. The site then sees where Fenir runs, but not who asked. Under each answer you see what was sent and read.").aside().padding(.top, 10)
                if let owner = web.owner { mine(all, web, owner) } else {
                    often(web.today, web.month).aside().padding(.top, 14)
                    if let limit = web.limit { Text("At most \(limit) a day").aside() }
                }
            } else if let problem {
                Trouble(why: problem)
                Quiet(title: "Try again") { Task { await load() } }
            } else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24) }
        }
        .task(id: model.household.changes["web"]) { await load() }
        .sheet(isPresented: $limits) { if let all { WebLimit(all: all) } }
        .sheet(isPresented: $adds) { if let all { NewNetwork(all: all) } }
    }

    private func load() async {
        do {
            try await all?.loadWeb()
            problem = nil
        } catch { if all?.web == nil, !Task.isCancelled { problem = error.inWords } }
        if all?.isOwner == true, let some = try? await model.household.account?.people() { people = some }
    }

    /// Who gets the words.
    static func who(_ web: Wire.Web) -> String {
        web.service == "parallel" ? web.note : String(localized: "The SearXNG that was set up here gets what a bot searches for, and passes it on to the search engines it is set to ask. They don’t get who asked.")
    }

    private func often(_ today: Int, _ month: Int) -> Text {
        month == 0 ? Text("No searches in the last 30 days") : Text("Searches today: \(today). In the last 30 days: \(month).")
    }

    @ViewBuilder private func mine(_ all: Providers, _ web: Wire.Web, _ owner: Wire.Web.Owner) -> some View {
        Text("What it is done with").modifier(ListHead())
        ForEach(WebService.allCases, id: \.self) { one in
            Button { go(one) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: one.name).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                        state(one, web, owner).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
                }
                .padding(.vertical, 8).frame(minHeight: 56).contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityElement(children: .combine)
        }
        Text("How often").modifier(ListHead())
        (web.limit.map { Text("At most for each person’s bots in a day: \($0). You see how often they did, not what for.") } ?? Text("There’s no limit. You see how often they did, not what for.")).aside().padding(.bottom, 8)
        ForEach(owner.people, id: \.person) { one in
            if let person = people.first(where: { $0.id == one.person }) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: person.name).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                    often(one.today, one.month).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
                }
                .frame(minHeight: 52).accessibilityElement(children: .combine)
            }
        }
        Quiet(title: web.limit == nil ? "Set a limit" : "Change the limit") { limits = true }
        Text("Your home stays closed").modifier(ListHead())
        Text("No bot opens an address in your home, such as the router’s page. Fenir finds the networks it is on by itself. If there are others, such as one for guests or behind a VPN, add them here.").aside()
        ForEach(owner.home, id: \.self) { one in
            HStack(spacing: 12) {
                Text(verbatim: one).font(.fenir(.mono, 15)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
                Button { networks.go { try await all.changeHome { $0.filter { $0 != one } } } } label: { Text(.removeNetwork).font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Remove \(one)").disabled(networks.isBusy)
            }
        }
        Trouble(why: networks.problem)
        Quiet(title: "Add a network") { adds = true }
    }

    private func state(_ one: WebService, _ web: Wire.Web, _ owner: Wire.Web.Owner) -> Text {
        switch one {
        case .parallel: web.service == "parallel" ? owner.key == nil ? Text("In use. Free, without an account.") : Text("In use, with your key") : owner.key == nil ? Text("Free, without an account.") : Text("With your key")
        case .searxng: web.service == "searxng" ? Text("In use, at \(owner.searxng ?? "")") : owner.searxng.map { Text("Set up at \($0)") } ?? Text("A search engine that you run yourself. Not set up.")
        case .firecrawl: owner.firecrawl.map { Text("Reads pages that need a browser, at \($0)") } ?? Text("Reads pages that show nothing without a browser. You run it yourself. Not set up.")
        }
    }
}

/// One of them: where it is or its key, and whether it is the one that is used.
struct WebServicePage: View {
    let model: AppModel
    let service: WebService
    @State private var text = ""
    @State private var isOutside = false
    @State private var trying = Trying()
    @State private var removing = Trying()
    @State private var said: String?
    @Environment(\.dismiss) private var dismiss

    private var all: Providers? { model.household.providers }

    var body: some View {
        SettingsPage(title: "\(service.name)") {
            if let all, let web = all.web, let owner = web.owner {
                switch service {
                case .parallel: parallel(all, web, owner)
                case .searxng: searxng(all, web, owner)
                case .firecrawl: firecrawl(all, owner)
                }
                if let said { Text(verbatim: said).aside().padding(.top, 10) }
            }
        }
        .onAppear {
            guard text.isEmpty, let owner = all?.web?.owner else { return }
            text = (service == .searxng ? owner.searxng : service == .firecrawl ? owner.firecrawl : nil) ?? ""
        }
    }

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder private func parallel(_ all: Providers, _ web: Wire.Web, _ owner: Wire.Web.Owner) -> some View {
        Text(verbatim: web.note).aside()
        if web.service != "parallel" {
            Go(title: "Search with Parallel", busy: "Trying one search", trying: removing) { change(all, ["service": .text("parallel")], removing, String(localized: "Bots search with Parallel now.")) }
            Trouble(why: removing.problem)
        }
        Entry(title: owner.key == nil ? "Key, if the free search isn’t enough" : "New key", text: $text, isSecret: true)
        Trouble(why: trying.problem)
        Go(title: "Try this key", busy: "Trying one search", trying: trying, isOff: typed.isEmpty) { change(all, ["key": .text(typed)], trying, String(localized: "The key works.")) { text = "" } }
        if owner.key != nil { Quiet(title: "Remove the key") { change(all, ["key": .null], trying, String(localized: "The key is removed.")) }.disabled(trying.isBusy) }
    }

    @ViewBuilder private func searxng(_ all: Providers, _ web: Wire.Web, _ owner: Wire.Web.Owner) -> some View {
        Text("A search engine that you run yourself. It gets what a bot searches for, and passes it on to the search engines it is set to ask.").aside()
        Entry(title: "Where it runs", text: $text, prompt: "http://homeserver:8080", kind: .URL)
        Trouble(why: trying.problem)
        Go(title: "Try it and use it", busy: "Trying one search", trying: trying, isOff: typed.isEmpty) { change(all, ["searxng": .text(typed), "service": .text("searxng")], trying, String(localized: "SearXNG works. Bots search with it now.")) }
        if owner.searxng != nil {
            Quiet(title: web.service == "searxng" ? "Remove it, and search with Parallel" : "Remove it") {
                change(all, web.service == "searxng" ? ["searxng": .null, "service": .text("parallel")] : ["searxng": .null], removing, String(localized: "SearXNG is removed.")) { text = "" }
            }
            .disabled(removing.isBusy)
            Trouble(why: removing.problem)
        }
    }

    /// It opens whatever a page leads to by itself, past Fenir's own check, so the owner has to say that it can't reach the home.
    @ViewBuilder private func firecrawl(_ all: Providers, _ owner: Wire.Web.Owner) -> some View {
        Text("Reads pages that show nothing without a browser, and gets their addresses for that. You run it yourself.").aside()
        Entry(title: "Where it runs", text: $text, prompt: "http://homeserver:3002", kind: .URL)
        Turn(title: "It can’t reach anything in my home", more: Text("It follows wherever a page leads, and Fenir can’t stop it there. So it has to run where your home is out of its reach."), isOn: isOutside) { isOutside = $0 }.padding(.top, 8)
        Trouble(why: trying.problem)
        Go(title: "Try it and use it", busy: "Trying one page", trying: trying, isOff: typed.isEmpty || !isOutside) { change(all, ["firecrawl": .text(typed), "outside": .yes(true)], trying, String(localized: "Firecrawl works.")) }
        if owner.firecrawl != nil {
            Quiet(title: "Remove it") { change(all, ["firecrawl": .null], removing, String(localized: "Firecrawl is removed.")) { text = "" } }.disabled(removing.isBusy)
            Trouble(why: removing.problem)
        }
    }

    private func change(_ all: Providers, _ body: [String: JSON], _ trying: Trying, _ words: String, then: @escaping () -> Void = {}) {
        said = nil
        trying.go {
            try await all.changeWeb(body)
            then()
            said = words
            AccessibilityNotification.Announcement(words).post()
        }
    }
}

/// One thing to fill in, over the page that it belongs to.
private struct Asking<Content: View>: View {
    let title: LocalizedStringResource
    let trying: Trying
    let isOff: Bool
    let save: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    content()
                    Trouble(why: trying.problem)
                }
                .disabled(trying.isBusy).padding(24)
            }
            .background(Color.raised)
            .navigationTitle(Text(title)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(.cancelRename) { dismiss() }.disabled(trying.isBusy) }
                ToolbarItem(placement: .confirmationAction) { if trying.isBusy { ProgressView() } else { Button(.save, action: save).disabled(isOff) } }
            }
        }
        .tint(.turn).presentationDetents([.medium, .large]).interactiveDismissDisabled(trying.isBusy)
    }
}

private struct WebLimit: View {
    let all: Providers
    @State private var text = ""
    @State private var trying = Trying()
    @Environment(\.dismiss) private var dismiss
    private var limit: Int? { Int(text.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        Asking(title: "Searches a day for each person", trying: trying, isOff: limit == nil, save: { save(limit) }) {
            TextField("Searches a day for each person", text: $text, prompt: Text(50, format: .number)).keyboardType(.numberPad).modifier(PlaceToWrite())
            if all.web?.limit != nil { Quiet(title: "Take the limit away") { save(nil) } }
        }
        .onAppear { text = all.web?.limit.map(String.init) ?? "" }
    }

    private func save(_ limit: Int?) {
        trying.go {
            try await all.changeWeb(["limit": limit.map { .number($0) } ?? .null])
            dismiss()
        }
    }
}

private struct NewNetwork: View {
    let all: Providers
    @State private var text = ""
    @State private var trying = Trying()
    @Environment(\.dismiss) private var dismiss
    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Asking(title: "Add a network", trying: trying, isOff: typed.isEmpty, save: save) {
            Text("The network’s addresses").modifier(ListHead(isFirst: true))
            TextField("The network’s addresses", text: $text, prompt: Text(verbatim: "203.0.113.0/24")).keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled().modifier(PlaceToWrite())
        }
    }

    private func save() {
        trying.go {
            try await all.changeHome { $0.contains(typed) ? $0 : $0 + [typed] }
            dismiss()
        }
    }
}
