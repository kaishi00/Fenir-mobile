import SwiftUI
import Testing
import UIKit
@testable import Fenir

/// Tasks and sessions on the real pages.
@MainActor struct BesideScreenTests {
    private func window(_ page: UIViewController, _ look: UIUserInterfaceStyle = .dark) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = look
        window.rootViewController = page
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func picture(_ window: UIWindow, _ name: String) async throws {
        try await Task.sleep(for: .milliseconds(700))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        Attachment.record(try #require(image.pngData()), named: "\(name).png")
    }

    /// Opened over its bot's chat, it leads back there, and from Home back to Home.
    @Test(.shows("bot.conversations")) func aTaskLeadsBackToWhereItWasOpened() async throws {
        let feed = await BesidesTests.feed(Busy()), model = AppModel(household: feed.household), root = RootController(model: model)
        defer { feed.live.end(forget: true) }
        let window = window(root)
        model.open("c")
        try await Task.sleep(for: .milliseconds(600))
        model.openBeside("works")
        #expect(model.current == "works" && model.currentBot == "c")
        await until("its messages are there") { model.conversation("works")?.messages.count == 1 }
        try await picture(window, "a task")
        #expect(root.accessibilityPerformEscape() && model.current == "c")
        try await Task.sleep(for: .milliseconds(600))
        model.open(nil)
        try await picture(window, "home with tasks")
        model.openBeside("waits")
        try await Task.sleep(for: .milliseconds(600))
        #expect(root.accessibilityPerformEscape() && model.current == nil)
        // One that is deleted while it is open leaves its bot's chat.
        model.openBeside("s")
        try await Task.sleep(for: .milliseconds(600))
        try await feed.act(.delete, on: "s")
        #expect(model.current == "c")
        try await picture(window, "after a session was deleted")
    }

    @Test(.shows("task.find")) func theListsAndWhatATaskIs() async throws {
        let feed = await BesidesTests.feed(Busy()), model = AppModel(household: feed.household)
        defer { feed.live.end(forget: true) }
        let talk = model.conversations[0]
        let page = window(UIHostingController(rootView: BotPage(model: model, conversation: talk, facts: nil, grow: { _ in }, open: { _ in }, close: {})))
        try await picture(page, "a bot’s page with its lists")
        for list in [BesideList.tasks, .sessions] {
            for look in [UIUserInterfaceStyle.dark, .light] {
                let window = window(UIHostingController(rootView: NavigationStack { BesidesPage(model: model, bot: "c", list: list, open: { _ in }) }), look)
                try await picture(window, "\(list) \(look == .dark ? "dark" : "light")")
            }
        }
        for id in ["works", "waits"] {
            let window = window(UIHostingController(rootView: BesidePage(model: model, conversation: try #require(feed.conversation(id)), close: {}).background(Color.raised)))
            try await picture(window, "about the task \(id)")
        }
    }

    @Test(.shows("bot.make")) func whatBelongsToABot() async throws {
        let feed = await BesidesTests.feed(Busy()), model = AppModel(household: feed.household)
        defer { feed.live.end(forget: true) }
        try await feed.loadModels()
        for look in [UIUserInterfaceStyle.dark, .light] {
            let name = look == .dark ? "dark" : "light"
            try await picture(window(UIHostingController(rootView: NavigationStack { TextsPage(model: model, bot: "c") }), look), "job and personality \(name)")
            try await picture(window(UIHostingController(rootView: NavigationStack { PicturePage(model: model, bot: "c") }), look), "picture \(name)")
            let film = PickedPicture(kind: .film, file: URL(filePath: "/none.mov"), first: try #require(UIImage(systemName: "photo.artframe")), size: CGSize(width: 1600, height: 900), seconds: 42)
            try await picture(window(UIHostingController(rootView: NavigationStack { ScrollView { PictureChooser(source: film, give: { _ in }, done: {}, back: {}) }.background(Color.raised) }), look), "part of a film \(name)")
            try await picture(window(UIHostingController(rootView: NavigationStack { ModelPage(model: model, bot: "c", forTasks: false) }), look), "model \(name)")
            try await picture(window(UIHostingController(rootView: NavigationStack { MemoriesPage(model: model, bot: "c") }), look), "what it remembers \(name)")
        }
        try await picture(window(UIHostingController(rootView: NavigationStack { ModelPage(model: model, bot: "c", forTasks: true) })), "model for tasks")
    }

    /// The browser at the end of a sign-in finds the app, and only with what belongs to this sign-in.
    @Test(.shows("chatgpt.sign-in")) func theBrowserFindsTheApp() async throws {
        let landing = try #require(Landing(URL(string: "https://auth.openai.com/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A14559%2Fauth%2Fcallback&state=s1")!)), place = LandingPlace()
        var found: [String] = []
        place.open(landing) { found.append($0) }
        defer { place.close() }
        func ask(_ path: String) async -> Int? {
            ((try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:14559\(path)")!))?.1 as? HTTPURLResponse)?.statusCode
        }
        var said: Int?
        let end = ContinuousClock.now + .seconds(10)
        while said == nil, .now < end { // it takes a moment to listen
            said = await ask("/auth/callback?code=c&state=other")
            if said == nil { try await Task.sleep(for: .milliseconds(50)) }
        }
        #expect(said == 404 && found.isEmpty)
        #expect(await ask("/auth/callback?code=c&state=s1") == 200)
        await until("the app has it") { found == ["http://localhost:14559/auth/callback?code=c&state=s1"] }
    }

    @Test(.shows("account.end-session")) func settingsAndWhatIsBehindThem() async throws {
        let feed = await BesidesTests.feed(Busy()), model = AppModel(household: feed.household)
        defer { feed.live.end(forget: true) }
        feed.household.codes["i"] = "abc-1"
        try await picture(window(RootController(model: model)), "home before settings")
        try await picture(window(UIHostingController(rootView: SettingsView(model: model) {})), "settings of a real person")
        for look in [UIUserInterfaceStyle.dark, .light] {
            let name = look == .dark ? "dark" : "light"
            try await picture(window(UIHostingController(rootView: NavigationStack { AboutPage(model: model) }), look), "about you \(name)")
            try await picture(window(UIHostingController(rootView: NavigationStack { DevicesPage(model: model) }), look), "devices \(name)")
            try await picture(window(UIHostingController(rootView: NavigationStack { BotOrderPage(model: AppModel(household: MadeUp.household(now: .now, quick: true))) }), look), "order of the bots \(name)")
            try await picture(window(UIHostingController(rootView: NavigationStack { PeoplePage(model: model) }), look), "people \(name)")
            let page = window(UIHostingController(rootView: NavigationStack { TokensPage(model: model) }), look)
            page.frame.size.height = 1700
            try await picture(page, "tokens \(name)")
            func show(_ name: String, height: CGFloat = 900, _ page: some View) async throws {
                let page = window(UIHostingController(rootView: NavigationStack { page }), look)
                page.frame.size.height = height
                try await picture(page, name)
            }
            try await show("model accounts \(name)", height: 1300, ModelAccountsPage(model: model) { _ in })
            try await show("an address \(name)", height: 1300, AccountPage(model: model, id: "a"))
            try await show("a refused key \(name)", AccountPage(model: model, id: "k"))
            try await show("a new key \(name)", AddKeyPage(model: model, provider: .anthropic))
            try await show("default send action \(name)", SendingPage(model: model))
            try await show("Claude plan \(name)", ClaudePage(model: model))
            try await show("web search \(name)", height: 1500, WebPage(model: model) { _ in })
            try await show("SearXNG \(name)", WebServicePage(model: model, service: .searxng))
        }
        try await picture(window(UIHostingController(rootView: NavigationStack { NotificationsPage() })), "notifications")
        try await picture(window(UIHostingController(rootView: NavigationStack { LookPage() })), "appearance")
    }

    /// The pages of a Fenir that nobody has set up, and Home while nothing can answer.
    @Test func aNewFenir() async throws {
        let fenir = TwoPeople()
        fenir.isNew = true
        for look in [UIUserInterfaceStyle.dark, .light] {
            let name = look == .dark ? "dark" : "light"
            let gate = Gate(device: "Test", way: { _ in fenir }) { _, _, _, _ in }
            let window = window(GateController(gate: gate), look)
            gate.place = "fenir.local"
            gate.find()
            await until("nobody has set it up") { gate.step == .new && gate.busy == nil }
            try await picture(window, "a new Fenir \(name)")
            (gate.code, gate.name) = ("K7Q2", "Ana")
            gate.useSetUpCode()
            try await picture(window, "who sets it up \(name)")
            let feed = await BesidesTests.feed(Busy()), model = AppModel(household: feed.household)
            defer { feed.live.end(forget: true) }
            await until("its models are known") { feed.household.models != nil }
            feed.household.models?.models = []
            feed.household.models?.loading = []
            try await picture(self.window(RootController(model: model), look), "home without a model \(name)")
        }
    }

    /// A swipe on a page behind Settings leads back to them, and not out of them.
    @Test func settingsOpenOverEverything() async throws {
        let feed = await BesidesTests.feed(Busy()), model = AppModel(household: feed.household), root = RootController(model: model)
        defer { feed.live.end(forget: true) }
        let window = window(root)
        root.openSettings()
        try await picture(window, "settings over home")
        #expect(root.accessibilityPerformEscape())
        try await picture(window, "home after settings")
    }
}
