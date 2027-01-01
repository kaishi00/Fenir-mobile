import SwiftUI
import Testing
import UIKit
@testable import Fenir

/// Reminders, scheduled tasks and Inbox on the real pages.
@MainActor struct PlanScreenTests {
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

    private func begun(_ plans: Plans = Plans()) async throws -> (Feed, AppModel) {
        let feed = PlanTests.feed(plans), schedules = try #require(feed.household.schedules)
        await until("they are there") { schedules.all != nil && schedules.came.count == 2 && feed.household.conversations.first?.messages.count == 3 }
        return (feed, AppModel(household: feed.household))
    }

    /// From Home to the page with all of them and to Inbox, and from there to the conversation that one is.
    @Test(.shows("schedule.run")) func homeLeadsToThemAndInboxToAConversation() async throws {
        let (feed, model) = try await begun(), root = RootController(model: model), window = window(root)
        defer { feed.live.end(forget: true) }
        try await picture(window, "home with what comes up")
        root.openPlan(at: .inbox)
        await until("Inbox is open") { root.presentedViewController != nil }
        try await picture(window, "inbox over home")
        let page = try #require(root.presentedViewController as? UIHostingController<PlanPages>)
        page.rootView.open("r2")
        await until("it is open") { model.current == "r2" && root.presentedViewController == nil }
        await until("it is read") { feed.household.schedules?.unread == 0 }
        try await picture(window, "what came of a scheduled task")
        #expect(root.accessibilityPerformEscape() && model.current == nil, "it was opened over Home")
        model.open("c")
        try await picture(window, "a reminder and a wish in a chat")
        // A card grows and shrinks with what the person does.
        model.conversations[0].plan("m1/wish", .agree(true))
        model.conversations[0].plan("m2", .done)
        await until("both are done") { model.conversations[0].messages.contains { if case .reminder(let it) = $0.kind { it.isDone } else { false } } && feed.household.schedules?.asks.isEmpty == true }
        try await picture(window, "a reminder that was done")
    }

    @Test(.shows("remind.zone"), arguments: [UIUserInterfaceStyle.dark, .light]) func thePages(look: UIUserInterfaceStyle) async throws {
        let plans = Plans()
        plans.here = "Europe/Lisbon"
        let (feed, model) = try await begun(plans), name = look == .dark ? "dark" : "light"
        defer { feed.live.end(forget: true) }
        let daily = try #require(feed.household.schedules?.all?.schedules.first { $0.id == "daily" })
        for (place, title) in [(PlanPlace.comingUp, "coming up"), (.inbox, "inbox"), (.schedule("job"), "a scheduled task"), (.add(isTask: false), "a new reminder"), (.add(isTask: true), "a new scheduled task"), (.change(daily), "changing a reminder"), (.zone, "time zone")] {
            try await picture(window(UIHostingController(rootView: PlanPages(model: model, root: place, open: { _ in }, close: {})), look), "\(title) \(name)")
        }
    }

    /// Large letters, and read from the right.
    @Test func thePagesFitOthersToo() async throws {
        let (feed, model) = try await begun()
        defer { feed.live.end(forget: true) }
        for (place, title) in [(PlanPlace.comingUp, "coming up"), (.inbox, "inbox"), (.schedule("job"), "a scheduled task"), (.add(isTask: true), "a new scheduled task")] {
            let page = PlanPages(model: model, root: place, open: { _ in }, close: {})
            try await picture(window(UIHostingController(rootView: page.environment(\.dynamicTypeSize, .accessibility2))), "\(title), large")
            try await picture(window(UIHostingController(rootView: page.environment(\.layoutDirection, .rightToLeft))), "\(title), from the right")
        }
    }
}
