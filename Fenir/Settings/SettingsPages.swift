import SwiftUI

/// Light or dark on this phone, whoever uses it.
enum Brightness: String, CaseIterable {
    case automatic, dark, light
    static let key = "look.brightness"
    static var saved: Brightness { UserDefaults.standard.string(forKey: key).flatMap(Brightness.init) ?? .automatic }

    var name: LocalizedStringResource {
        switch self {
        case .automatic: .automaticLook
        case .dark: .darkLook
        case .light: .lightLook
        }
    }
    var style: UIUserInterfaceStyle {
        switch self {
        case .automatic: .unspecified
        case .dark: .dark
        case .light: .light
        }
    }
    @MainActor func wear() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { UIView.transition(with: window, duration: Motion.isCalm ? 0 : 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) { window.overrideUserInterfaceStyle = self.style } }
        }
    }
}

/// How each of these pages stands.
struct SettingsPage<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content).padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.page)
        .navigationTitle(Text(title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension Text {
    /// What explains something.
    func aside() -> some View { font(.fenir(.text, 15)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
}

/// Why something didn't work. VoiceOver says it when it comes.
struct Trouble: View {
    let why: String?
    var body: some View {
        if let why {
            Text(verbatim: why).font(.fenir(.medium, 15)).foregroundStyle(Color.broken).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                .onChange(of: why, initial: true) { _, why in AccessibilityNotification.Announcement(why).post() }
        }
    }
}

struct LookPage: View {
    @AppStorage(Brightness.key) private var brightness = Brightness.automatic

    var body: some View {
        SettingsPage(title: .appearance) {
            ForEach(Brightness.allCases, id: \.self) { one in
                Button {
                    brightness = one
                    one.wear()
                } label: {
                    HStack {
                        Text(one.name).font(.fenir(one == brightness ? .strong : .text, 17)).foregroundStyle(Color.ink)
                        Spacer(minLength: 12)
                        if one == brightness { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.turn) }
                    }
                    .frame(minHeight: 48).contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(one == brightness ? .isSelected : [])
            }
            Text("Automatic goes by what the phone does.").aside().padding(.top, 8)
        }
    }
}

struct NotificationsPage: View {
    private let notices = Notices.shared
    @State private var preview = Notices.shared.preview
    @State private var unlockFirst = Notices.shared.unlockFirst
    @State private var isBusy = false
    @Environment(\.openURL) private var openURL

    private var isOn: Bool { [.on, .noRelay, .failed].contains(notices.state) }

    var body: some View {
        SettingsPage(title: .notifications) {
            turn("Tell me on this phone", "When an answer is there that you haven’t read on any device, when one broke off, or when a bot needs you.", Binding { isOn } set: { on in
                guard !isBusy else { return }
                isBusy = true
                Task {
                    if on { await notices.turnOn() } else { await notices.turnOff() }
                    isBusy = false
                }
            })
            switch notices.state {
            case .notAllowed:
                Text("The phone doesn’t let Fenir show notifications. You can allow it in the phone’s settings.").aside()
                Button("Open the phone’s settings") { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) }.font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(minHeight: 44)
            case .noRelay: Trouble(why: String(localized: "Your Fenir has no service for iPhones yet, so nothing comes until it does."))
            case .failed: Trouble(why: String(localized: "It didn’t work yet. Fenir tries again when the app starts."))
            case .on, .off: EmptyView()
            }
            if isOn {
                turn("Show what was written", "Anyone who sees this phone can read it, also while it’s locked. Without this, a notification only names the bot.", Binding { preview } set: { preview = $0; notices.preview = $0 })
                turn("Unlock before something runs", "“Run once” on a locked phone asks for your face, finger or code first. “Don’t run” never does.", Binding { unlockFirst } set: { unlockFirst = $0; notices.unlockFirst = $0 })
            }
        }
        .animation(Motion.isCalm ? nil : Motion.normal, value: isOn)
    }

    private func turn(_ title: LocalizedStringResource, _ more: LocalizedStringResource, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.fenir(.medium, 17)).foregroundStyle(Color.ink)
                Text(more).font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
            }
            .padding(.trailing, 12)
        }
        .padding(.trailing, 2)
        .tint(.turn)
        .padding(.vertical, 12)
    }
}

/// What all of a person's bots know about them.
struct AboutPage: View {
    let model: AppModel
    /// As it was when the person began. Nil until it came.
    @State private var was: String?
    @State private var text = ""
    @State private var isSaving = false
    @State private var problem: String?
    @State private var saved = 0
    @FocusState private var isWriting: Bool

    private var account: (any OwnAccount)? { model.household.account }
    private var isChanged: Bool { was != nil && text != was }

    var body: some View {
        SettingsPage(title: "About you") {
            Text("All of your bots read this before they answer, in every chat. Write what they should always know: what to call you, who you live with, what you do. Only you change it, and nobody else here sees it.").aside().padding(.bottom, 14)
            if was != nil {
                TextField("Call me Ana. I live in Lyon with two children and a dog.", text: $text, axis: .vertical).lineLimit(6...).focused($isWriting).modifier(PlaceToWrite(color: .raised)).disabled(isSaving)
            } else if problem == nil { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24) } else {
                Button("Try again") { Task { await load() } }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44)
            }
            Trouble(why: problem)
        }
        .toolbar {
            if isChanged { ToolbarItem(placement: .cancellationAction) { Button(.cancelRename) { text = was ?? "" }.disabled(isSaving) } }
            ToolbarItem(placement: .confirmationAction) { if isSaving { ProgressView() } else { Button(.save, action: save).disabled(!isChanged) } }
        }
        // Going back isn't meant to throw away what was written.
        .navigationBarBackButtonHidden(isChanged)
        .task(id: model.household.changes["profile"]) { await load() }
        .sensoryFeedback(.success, trigger: saved)
    }

    /// What is being written stays, and Fenir says so when it is saved.
    private func load() async {
        if isChanged || isSaving { return }
        problem = nil
        do {
            guard let now = try await account?.about(), !isChanged, !isSaving else { return }
            (was, text) = (now, now)
        } catch { if was == nil, !Task.isCancelled { problem = error.inWords } }
    }

    private func save() {
        guard let account, let was, !isSaving else { return }
        isSaving = true
        isWriting = false
        problem = nil
        Task {
            do {
                let now = try await account.saveAbout(text, was: was)
                (self.was, text) = (now, now)
                saved += 1
            } catch { problem = error.inWords }
            isSaving = false
        }
    }
}

struct DevicesPage: View {
    let model: AppModel
    @State private var all: [Wire.Device]?
    @State private var problem: String?
    @State private var said: String?
    /// The devices that are being signed out.
    @State private var leaves: Set<String> = []
    @State private var changes = false

    private var account: (any OwnAccount)? { model.household.account }
    private var others: [Wire.Device] { (all ?? []).filter { $0.id != account?.me.session }.sorted { $0.seen > $1.seen } }

    var body: some View {
        SettingsPage(title: "Devices & password") {
            Text("Where you’re signed in").modifier(ListHead(isFirst: true))
            if let here = all?.first(where: { $0.id == account?.me.session }) { line(here.device, Text("This phone")) }
            ForEach(others) { one in
                HStack(spacing: 12) {
                    line(one.device, Text("Last used \(Date(timeIntervalSince1970: Double(one.seen) / 1000).formatted(.relative(presentation: .named)))"))
                    if leaves.contains(one.id) { ProgressView() } else {
                        Button("Sign out") { end([one]) }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minWidth: 44, minHeight: 44).accessibilityLabel("Sign out \(one.device)")
                    }
                }
            }
            if all == nil, problem == nil { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24) }
            if others.count > 1 { Button("Sign out all the others") { end(others) }.font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(minHeight: 48).disabled(!leaves.isEmpty) }
            Trouble(why: problem)
            if problem != nil, all == nil { Button("Try again") { Task { await load() } }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44) }
            if let said { Text(verbatim: said).aside().padding(.vertical, 8) }
            Text(.password).modifier(ListHead())
            Button("Change your password") { changes = true }.font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(minHeight: 48)
        }
        .task(id: model.household.changes["devices"]) { await load() }
        .sheet(isPresented: $changes) {
            NewPassword(model: model) {
                said = String(localized: "Your password is changed, and your other devices are signed out.")
                Task { await load() }
            }
        }
    }

    private func line(_ name: String, _ more: Text) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: name).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
            more.font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            all = try await account?.devices()
            if leaves.isEmpty { problem = nil }
        } catch { if all == nil, !Task.isCancelled { problem = error.inWords } }
    }

    private func end(_ some: [Wire.Device]) {
        guard let account else { return }
        let some = some.filter { !leaves.contains($0.id) }
        leaves.formUnion(some.map(\.id))
        (problem, said) = (nil, nil)
        Task {
            for one in some {
                do {
                    try await account.signOut(one.id)
                    all?.removeAll { $0.id == one.id }
                    said = some.count > 1 ? String(localized: "The others are signed out. A notification that was already on its way there can still show.") : String(localized: "\(one.device) is signed out. A notification that was already on its way there can still show.")
                } catch is NoAnswer { problem = String(localized: "No answer came, so it isn’t known whether \(one.device) is signed out. Try again when Fenir is back.") } catch { problem = error.inWords }
                leaves.remove(one.id)
            }
        }
    }
}

private struct NewPassword: View {
    let model: AppModel
    let done: () -> Void
    @State private var now = ""
    @State private var next = ""
    @State private var isSaving = false
    @State private var problem: String?
    @FocusState private var isInFirst: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    // So that a password manager knows whose it is.
                    TextField(text: .constant(model.household.person.name)) { Text(.name) }.textContentType(.username).frame(width: 1, height: 1).opacity(0.01).accessibilityHidden(true).allowsHitTesting(false)
                    Text("The one you use now").modifier(ListHead())
                    SecureField("The one you use now", text: $now, prompt: Text(verbatim: "")).textContentType(.password).focused($isInFirst).modifier(PlaceToWrite())
                    Text("New password").modifier(ListHead())
                    SecureField("New password", text: $next, prompt: Text(verbatim: "")).textContentType(.newPassword).modifier(PlaceToWrite())
                    Text("At least \(Gate.shortest) characters").aside()
                    Text("Your other devices are signed out when you save it.").aside()
                    Trouble(why: problem)
                }
                .disabled(isSaving)
                .padding(24)
            }
            .background(Color.raised)
            .navigationTitle(Text("Change your password"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(.cancelRename) { dismiss() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) { if isSaving { ProgressView() } else { Button(.save, action: save).disabled(now.isEmpty || next.count < Gate.shortest) } }
            }
        }
        .tint(.turn)
        .interactiveDismissDisabled(isSaving)
        .onAppear { isInFirst = true }
    }

    private func save() {
        guard let account = model.household.account, !isSaving else { return }
        isSaving = true
        problem = nil
        Task {
            do {
                try await account.change(password: now, to: next)
                done()
                dismiss()
            } catch is NoAnswer { problem = String(localized: "No answer came, so it may be changed already. If the old one is refused next time, it was.") } catch { problem = error.inWords }
            isSaving = false
        }
    }
}

struct PeoplePage: View {
    let model: AppModel
    @State private var people: [Wire.Someone]?
    @State private var invites: [Wire.Invite] = []
    @State private var problem: String?
    @State private var said: String?
    @State private var leaves: Set<String> = []
    @State private var invitesSomeone = false

    private var account: (any OwnAccount)? { model.household.account }
    private var isOwner: Bool { account?.me.role == "owner" }

    var body: some View {
        SettingsPage(title: .people) {
            Text("Everyone has their own bots, chats and memory. In Fenir, nobody can open someone else’s, not even the owner. Someone who can read the server’s disk still could, so keep that computer safe.").aside().padding(.bottom, 10)
            ForEach(people ?? []) { one in
                line(one.name) { if one.id == account?.me.person { Text("\(Self.role(one.role)), you") } else { Text(verbatim: Self.role(one.role)) } }
            }
            // Whoever just joined is a person now.
            ForEach(invites.filter { one in people?.contains { $0.name == one.name } != true }) { invited($0) }
            if people == nil, problem == nil { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24) }
            Trouble(why: problem)
            if problem != nil, people == nil { Button("Try again") { Task { await load() } }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44) }
            if let said { Text(verbatim: said).aside().padding(.vertical, 8) }
            if isOwner, people != nil {
                Button { invitesSomeone = true } label: { Label("Invite someone", systemImage: "plus").font(.fenir(.strong, 16)).foregroundStyle(Color.turn).frame(minHeight: 48).contentShape(.rect) }.buttonStyle(Press()).padding(.top, 10)
            }
        }
        .task(id: model.household.changes["people"]) { await load() }
        .sheet(isPresented: $invitesSomeone) {
            Inviting(model: model) { one in
                invites = invites.filter { $0.id != one.id } + [one]
                said = nil
            } unsure: { Task { await load() } }
        }
    }

    private static func role(_ role: String) -> String {
        switch role {
        case "owner": String(localized: "Household owner")
        case "guest": String(localized: .guest)
        default: String(localized: .member)
        }
    }

    private func line(_ name: String, @ViewBuilder more: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(verbatim: String(name.prefix(1))).font(.fenir(.display, 17)).foregroundStyle(Color.page).frame(width: 36, height: 36).background(Color.ink, in: .circle).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                more().font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func invited(_ one: Wire.Invite) -> some View {
        let until = Date(timeIntervalSince1970: Double(one.expires) / 1000)
        line(one.name) { if until > .now { Text("\(Self.role(one.role)), invited. The link works once, until \(until.formatted(date: .abbreviated, time: .shortened)).") } else { Text("\(Self.role(one.role)), invited. The link has expired. Withdraw it to invite them again.") } }
        HStack(spacing: 20) {
            if until > .now, let code = model.household.codes[one.id], let link = account?.link(code) {
                ShareLink(item: link) { Text("Share the link").font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44) }.accessibilityLabel("Share the link for \(one.name)")
            }
            if leaves.contains(one.id) { ProgressView() } else { Button(.withdraw) { withdraw(one) }.font(.fenir(.strong, 15)).foregroundStyle(Color.turn).frame(minHeight: 44).accessibilityLabel("Withdraw the invitation for \(one.name)") }
        }
        .padding(.leading, 50)
        if until > .now, model.household.codes[one.id] != nil { Text("The link is here only until you close Fenir, so send it now.").aside().padding(.leading, 50) }
    }

    private func load() async {
        guard let account else { return }
        do {
            let all = try await account.people(), invited = isOwner ? try await account.invites() : []
            (people, invites) = (all, invited)
            if leaves.isEmpty { problem = nil }
        } catch { if people == nil, !Task.isCancelled { problem = error.inWords } }
    }

    private func withdraw(_ one: Wire.Invite) {
        guard let account else { return }
        leaves.insert(one.id)
        (problem, said) = (nil, nil)
        Task {
            do {
                try await account.withdraw(one.id)
                invites.removeAll { $0.id == one.id }
                model.household.codes[one.id] = nil
                said = String(localized: "The link for \(one.name) no longer works.")
            } catch { problem = String(localized: "\(error.inWords) The link for \(one.name) may still work.") }
            leaves.remove(one.id)
        }
    }
}

private struct Inviting: View {
    let model: AppModel
    let made: (Wire.Invite) -> Void
    /// No answer came. It may be there.
    let unsure: () -> Void
    @State private var name = ""
    @State private var role = "member"
    @State private var isSaving = false
    @State private var problem: String?
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    private var called: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Their name").modifier(ListHead())
                    TextField("Their name", text: $name, prompt: Text(verbatim: "")).textInputAutocapitalization(.words).autocorrectionDisabled().focused($isWriting).modifier(PlaceToWrite())
                    Picker("As a member or a guest", selection: $role) {
                        Text(.member).tag("member")
                        Text(.guest).tag("guest")
                    }
                    .pickerStyle(.segmented).padding(.top, 14)
                    Text(role == "member" ? "Uses what you share, and can add model accounts of their own." : "Chats with the models you share.").aside()
                    Trouble(why: problem)
                }
                .disabled(isSaving)
                .padding(24)
            }
            .background(Color.raised)
            .navigationTitle(Text("Invite someone"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(.cancelRename) { dismiss() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) { if isSaving { ProgressView() } else { Button("Make the link", action: make).disabled(called.isEmpty) } }
            }
        }
        .tint(.turn)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isSaving)
        .onAppear { isWriting = true }
    }

    private func make() {
        guard let account = model.household.account, !isSaving else { return }
        isSaving = true
        problem = nil
        let called = called, role = role
        Task {
            do {
                let new = try await account.invite(called, as: role)
                model.household.codes[new.id] = new.code
                made(Wire.Invite(id: new.id, name: called, role: role, expires: new.expires))
                dismiss()
            } catch is NoAnswer {
                unsure()
                problem = String(localized: "No answer came. If \(called) is in the list when Fenir is back, withdraw that invitation and make a new one, because its link got lost.")
            } catch { problem = error.inWords }
            isSaving = false
        }
    }
}
