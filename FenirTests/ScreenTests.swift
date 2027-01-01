import SwiftUI
import Testing
import UIKit
@testable import Fenir

/// The real pages, with nobody touching them.
@MainActor struct ScreenTests {
    @Test func theFontsAreThere() {
        for face in [Lettering.Face.display, .displayMedium, .text, .medium, .strong, .mono] {
            #expect(UIFont(name: face.rawValue, size: 17) != nil, "\(face.rawValue)")
        }
    }

    @Test func everyPictureGivesAColor() {
        let colors = MadeUp.household(now: .now, quick: true).conversations.map(\.bot.color)
        #expect(colors.count == 4)
        for color in colors { #expect(color != .gray && color.takesDarkWords) }
    }

    /// Read from the right: what the person says stands at the left, and the answer begins at the right.
    @Test func aChatTurnsAround() throws {
        for turned in [false, true] {
            let chat = ChatController(conversation: MadeUp.household(now: .now, quick: true).conversations[1]) {}
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.traitOverrides.layoutDirection = turned ? .rightToLeft : .leftToRight
            window.rootViewController = chat
            window.isHidden = false
            chat.setSafeTop(59)
            chat.setCovered(80)
            window.layoutIfNeeded()
            let list = try #require(chat.view.subviews.compactMap { $0 as? UICollectionView }.first)
            list.contentOffset.y = -list.contentInset.top
            list.layoutIfNeeded()
            let mine = try #require(list.visibleCells.compactMap { $0 as? MineCell }.first)
            let bubble = mine.bubble.convert(mine.bubble.bounds, to: window)
            #expect(turned ? bubble.minX < 30 && bubble.maxX < 370 : bubble.maxX > 363 && bubble.minX > 23)
        }
    }

    /// Four hundred messages open at their end, and someone who reads back isn't moved by what comes in.
    @Test func aReaderIsLeftInPeace() async throws {
        let talk = MadeUp.household(now: .now, quick: true).conversations[0]
        let chat = ChatController(conversation: talk) {}
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = chat
        window.isHidden = false
        chat.setSafeTop(59)
        chat.setCovered(80)
        window.layoutIfNeeded()
        let list = try #require(chat.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(list.numberOfItems(inSection: 0) > 400)
        let end = list.contentSize.height + list.contentInset.bottom - list.bounds.height
        #expect(abs(list.contentOffset.y - end) < 1)

        // Both ends are one tap away, however far.
        func button(_ name: String) throws -> UIButton { try #require(chat.view.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == name }) }
        _ = chat.scrollViewShouldScrollToTop(list) // as if a finger had moved it
        list.contentOffset.y = end - 3000
        #expect(try button("to-top").alpha == 1 && button("to-end").alpha == 1)
        try button("to-top").sendActions(for: .primaryActionTriggered)
        try await Task.sleep(for: .seconds(1))
        #expect(abs(list.contentOffset.y + list.contentInset.top) < 1)
        #expect(try button("to-top").alpha == 0 && button("to-end").alpha == 1)
        try button("to-end").sendActions(for: .primaryActionTriggered)
        try await Task.sleep(for: .seconds(1))
        #expect(abs(list.contentOffset.y - (list.contentSize.height + list.contentInset.bottom - list.bounds.height)) < 1)
        #expect(try button("to-end").alpha == 0)

        _ = chat.scrollViewShouldScrollToTop(list) // the person went up
        list.contentOffset.y = end - 3000
        let approval = try #require(talk.waiting)
        talk.decide(approval.id, .once)
        let read = list.contentOffset.y
        while talk.isAnswering { try await Task.sleep(for: .milliseconds(5)) }
        #expect(abs(list.contentOffset.y - read) < 1)
        // "New message" is the way down now, so there is only one.
        #expect(try button("to-top").alpha == 1 && button("to-end").alpha == 0)

        // Their own message takes them to the end.
        talk.send("Thanks")
        while talk.isAnswering { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .seconds(1))
        #expect(abs(list.contentOffset.y - (list.contentSize.height + list.contentInset.bottom - list.bounds.height)) < 2)
    }
}
