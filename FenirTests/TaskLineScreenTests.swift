import SwiftUI
import Testing
import UIKit
@testable import Fenir

/// Tasks in a real chat on the real page.
@MainActor struct TaskLineScreenTests {
    private func chat(_ messages: [Message], _ look: UIUserInterfaceStyle = .dark) throws -> (Conversation, ChatController, UIWindow, UICollectionView) {
        let talk = MadeUp.household(now: .now, quick: true).conversations[1]
        talk.show(messages)
        let chat = ChatController(conversation: talk) {}, window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = look
        window.rootViewController = chat
        window.isHidden = false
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
    private func line(_ title: String, _ status: TaskStatus, _ text: String = "") -> TaskLine { TaskLine(task: title, title: title, status: status, text: text) }
    private func said(_ id: String, _ text: String) -> Message { Message(id: id, at: .now, kind: .mine(Mine(text))) }
    private func answer(_ id: String, _ text: String, _ tasks: [TaskLine] = [], _ state: Answer.State = .done) -> Message { Message(id: id, at: .now, kind: .answer(Answer(text: text, state: state, tasks: tasks))) }

    /// Each card has all the room that it needs, and nothing of it is cut off or stands over its neighbors.
    private func fits(_ list: UICollectionView) throws {
        for at in list.indexPathsForVisibleItems {
            let cell = try #require(list.cellForItem(at: at))
            guard cell.contentConfiguration != nil else { continue }
            let needs = cell.contentView.systemLayoutSizeFitting(CGSize(width: cell.bounds.width, height: UIView.layoutFittingCompressedSize.height), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            #expect(abs(needs.height - cell.bounds.height) < 1.5, "row \(at.item)")
        }
    }

    @Test(.shows("task.run", "task.together"), arguments: [UIUserInterfaceStyle.dark, .light]) func eachIsOneLine(look: UIUserInterfaceStyle) async throws {
        let name = look == .dark ? "dark" : "light"
        let few = [line("Shared conflict fixture", .done), line("Whitespace change", .running), line("A change of letters in names that are long enough for a second line", .needsYou, "Should README.md and readme.md count as one file?")]
        var failed = line("Look up the boiler", .failed, "The maker’s page didn’t answer.")
        failed.files = [Attached(id: "f", name: "what was found.md", size: 2100)]
        let (_, _, window, list) = try chat([said("1", "Try all three."), answer("2", "I’ll tell you when all of them have ended.", few), Message(id: "3", at: .now, kind: .task(failed)), answer("4", "Two are done. The boiler’s page is down, so I’ll need its model from you.")], look)
        try await picture(window, "tasks in a chat \(name)")
        try fits(list)
    }

    /// Many are one line. What opens makes room below it, and the line that was pressed stays where it is.
    @Test(.shows("task.together")) func manyAreOneLineThatOpens() async throws {
        let many = (1...9).map { line("Part \($0)", $0 < 6 ? .done : .running) } + [line("Part 10", .needsApproval)]
        let (_, chat, window, list) = try chat([said("1", "Do all of it."), answer("2", "Ten tasks are on their way.", many)])
        func height() throws -> CGFloat { try #require(list.layoutAttributesForItem(at: IndexPath(item: list.numberOfItems(inSection: 0) - 2, section: 0))).frame.height }
        try await picture(window, "many tasks")
        let folded = try height()
        chat.unfold("2")
        try await picture(window, "many tasks, all shown")
        try fits(list)
        #expect(list.contentOffset.y >= -list.contentInset.top - 1, "nothing is left under the message box")
        #expect(try height() > folded + 300)
        chat.unfold("2")
        try await picture(window, "many tasks, folded again")
        #expect(try height() == folded)
    }

    /// How a task is changes while someone reads something else.
    @Test(.shows("task.run")) func whatIsReadStaysWhereItIs() async throws {
        let more = (3...40).map { said("\($0)", "Number \($0)") }
        let (talk, _, window, list) = try chat([said("1", "Try it."), answer("2", "I will.", [line("Try it", .running)])] + more)
        _ = list.delegate?.scrollViewShouldScrollToTop?(list) // as someone who reads back
        list.contentOffset.y -= 600
        list.layoutIfNeeded()
        let at = try #require(list.indexPathsForVisibleItems.min()), before = try #require(list.layoutAttributesForItem(at: at)).frame.minY - list.contentOffset.y
        talk.show([said("1", "Try it."), answer("2", "I will.", [line("Try it", .needsYou, "Which one of the two should it be, the old one or the one that came yesterday?")])] + more)
        window.layoutIfNeeded()
        #expect(abs(try #require(list.layoutAttributesForItem(at: at)).frame.minY - list.contentOffset.y - before) < 1)
        // Also if something new stands below, before an answer that is still written.
        talk.show([said("1", "Try it."), answer("2", "I will.")] + more + [answer("41", "And", [], .writing)])
        let then = try #require(list.layoutAttributesForItem(at: at)).frame.minY - list.contentOffset.y
        talk.show([said("1", "Try it."), answer("2", "I will.")] + more + [Message(id: "t", at: .now, kind: .task(line("Another", .done))), answer("41", "And", [], .writing)])
        window.layoutIfNeeded()
        #expect(abs(try #require(list.layoutAttributesForItem(at: at)).frame.minY - list.contentOffset.y - then) < 1)
    }

    /// An answer that is still written keeps its words while its task begins above them.
    @Test(.shows("task.run")) func aTaskBeginsAboveTheAnswerThatStartsIt() async throws {
        let (talk, _, window, list) = try chat([said("1", "Try it."), answer("2", "I", [], .writing)])
        let rows = list.numberOfItems(inSection: 0)
        talk.show([said("1", "Try it."), answer("2", "I will.", [line("Try it", .running)], .writing)])
        #expect(list.numberOfItems(inSection: 0) == rows + 1)
        talk.show([said("1", "Try it."), answer("2", "I will.", [line("Try it", .done)])])
        #expect(list.numberOfItems(inSection: 0) == rows + 1)
        window.layoutIfNeeded()
        #expect(list.cellForItem(at: IndexPath(item: rows, section: 0)) is AnswerCell, "its words are last")
    }
}
