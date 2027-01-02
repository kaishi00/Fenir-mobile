import SwiftUI
import Testing
import UIKit
@testable import Fenir

/// Commands in a real chat on the real page, and the page that shows them.
@MainActor struct RanScreenTests {
    private func window(_ page: UIViewController, _ look: UIUserInterfaceStyle = .dark) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = look
        window.rootViewController = page
        window.isHidden = false
        return window
    }
    private func chat(_ messages: [Message], _ look: UIUserInterfaceStyle = .dark) throws -> (Conversation, ChatController, UIWindow, UICollectionView) {
        let talk = MadeUp.household(now: .now, quick: true).conversations[1]
        talk.show(messages)
        let chat = ChatController(conversation: talk) {}, window = window(chat, look)
        chat.setSafeTop(59)
        chat.setCovered(80)
        window.layoutIfNeeded()
        return (talk, chat, window, try #require(chat.view.subviews.compactMap { $0 as? UICollectionView }.first))
    }
    private func picture(_ window: UIWindow, _ name: String) async throws {
        try await Task.sleep(for: .milliseconds(700))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        Attachment.record(try #require(image.pngData()), named: "\(name).png")
    }
    private func said(_ id: String, _ text: String) -> Message { Message(id: id, at: .now, kind: .mine(Mine(text))) }
    private func answer(_ id: String, _ text: String, _ commands: [Ran], _ state: Answer.State = .done) -> Message {
        var answer = Answer(text: text, state: state)
        answer.commands = commands
        answer.steps = commands.map { _ in Step(tool: "run", of: nil) }
        answer.isBetweenSteps = true
        answer.workedSeconds = 6
        return Message(id: id, at: .now, kind: .answer(answer))
    }
    private var ended: Ran {
        Ran(id: "ended", text: "pnpm install\npnpm test --filter server", state: .ended(1), isBoxed: true, sites: ["registry.npmjs.org"], anySite: true,
            output: .init(head: "Lockfile is up to date\nTests: 212 passed, 1 failed", tail: "a very long line that goes on beyond the edge of any phone, to be read sideways\nDone in 41 s\n", bytes: 48_000), rest: .saved)
    }
    private var runs: Ran { Ran(id: "runs", text: "make -j8 a target with a name that is too long for one line", state: .running, isBoxed: false) }

    @Test(.shows("commands.see"), arguments: [UIUserInterfaceStyle.dark, .light]) func whatGoesOnIsUnderTheAnswer(look: UIUserInterfaceStyle) async throws {
        var lost = Ran(id: "lost", text: "./publish.sh", state: .unknown, isBoxed: false), away = Ran(id: "away", text: "uname -a", state: .running)
        (lost.why, away.machine, away.isStopping, away.problem) = ("The computer went off while it ran.", "workshop", true, "Fenir can’t be reached, so the command may go on. Try again when it’s back.")
        let (_, _, window, list) = try chat([said("1", "Run the tests."), answer("2", "One of them fails.", [ended]), said("3", "And build it."), answer("4", "It is being built.", [ended, lost, runs, away])], look)
        try await picture(window, "commands in a chat \(look == .dark ? "dark" : "light")")
        for at in list.indexPathsForVisibleItems {
            let cell = try #require(list.cellForItem(at: at))
            guard cell.contentConfiguration != nil else { continue }
            let needs = cell.contentView.systemLayoutSizeFitting(CGSize(width: cell.bounds.width, height: UIView.layoutFittingCompressedSize.height), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            #expect(abs(needs.height - cell.bounds.height) < 1.5, "row \(at.item)")
        }
    }

    /// Messages that wait for the bot, each with why and what can be done with it.
    @Test(.shows("chat.queue"), arguments: [UIUserInterfaceStyle.dark, .light]) func whatWaitsSaysWhy(look: UIUserInterfaceStyle) async throws {
        func waits(_ id: String, _ text: String, _ turn: InQueue) -> Message { Message(id: id, at: .now, kind: .mine(Mine(text, state: .queued(turn)))) }
        let (_, _, window, list) = try chat([said("1", "Run the tests."), answer("2", "They are running.", [runs], .writing), waits("3", "Then build it.", InQueue(ways: [.steer, .interrupt])),
                                             waits("4", "And tell me how long that took.", InQueue(isHeld: true)), waits("5", "Not that one.", InQueue(doing: .remove)), waits("6", "Look at this.", InQueue(steers: true, problem: "Fenir can’t be reached. Try again when it’s back."))], look)
        try await picture(window, "messages that wait \(look == .dark ? "dark" : "light")")
        for at in list.indexPathsForVisibleItems {
            let cell = try #require(list.cellForItem(at: at))
            guard cell.contentConfiguration != nil else { continue }
            let needs = cell.contentView.systemLayoutSizeFitting(CGSize(width: cell.bounds.width, height: UIView.layoutFittingCompressedSize.height), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            #expect(abs(needs.height - cell.bounds.height) < 1.5, "row \(at.item)")
        }
    }

    /// The line above an answer leads to what it ran, also pressed a little above it. One without commands leads nowhere.
    @Test(.shows("commands.see")) func theLineAboveTheAnswerLeadsToThem() throws {
        let (_, chat, _, list) = try chat([said("1", "Run the tests."), answer("2", "One of them fails.", [ended]), answer("3", "Nothing ran.", [])])
        var opened: [String] = []
        chat.openCommands = { message, command in opened.append(message + (command ?? "")) }
        let cells = (0..<list.numberOfItems(inSection: 0)).compactMap { list.cellForItem(at: IndexPath(item: $0, section: 0)) as? AnswerCell }
        #expect(cells.count == 2)
        for cell in cells {
            for y in [CGFloat(-10), 6] {
                let hit = list.hitTest(list.convert(CGPoint(x: 20, y: y), from: cell), with: nil)
                (hit as? UIButton)?.sendActions(for: .primaryActionTriggered)
            }
        }
        #expect(opened == ["2", "2"])
    }

    /// A command comes, goes on and ends while the answer is written and after it, and there is one card for it at most.
    @Test(.shows("commands.see")) func theyComeAndGoWithoutLeavingAnythingBehind() async throws {
        let (talk, _, window, list) = try chat([said("1", "Build it."), answer("2", "", [], .thinking)])
        func cards() -> Int { list.numberOfItems(inSection: 0) }
        let bare = cards()
        talk.show([said("1", "Build it."), answer("2", "", [runs], .thinking)])
        #expect(cards() == bare + 1)
        try await picture(window, "a command while it works")
        talk.show([said("1", "Build it."), answer("2", "It is being built.", [runs])])
        #expect(cards() == bare + 1, "it goes on after the answer")
        var over = runs
        over.state = .ended(0)
        talk.show([said("1", "Build it."), answer("2", "It is being built.", [over])])
        #expect(cards() == bare)
        window.layoutIfNeeded()
        try await picture(window, "a command that ended")
    }

    @Test(.shows("commands.run", "work.output"), arguments: [UIUserInterfaceStyle.dark, .light]) func oneIsThereWithAllThereIsToKnow(look: UIUserInterfaceStyle) async throws {
        let home = MadeUp.household(now: .now, quick: true), talk = home.conversations[1], name = look == .dark ? "dark" : "light"
        talk.show([answer("2", "One of them fails.", [ended, runs])])
        for (command, what) in [("ended", "one command"), (nil, "all commands")] {
            let window = window(UIHostingController(rootView: RanPage(model: AppModel(household: home), conversation: talk, message: "2", command: command) {}), look)
            try await picture(window, "\(what) \(name)")
        }
    }
}
