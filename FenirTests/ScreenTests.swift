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

    @Test func everyFaceGivesAColor() {
        let green = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let colors = MadeUp.household(now: .now, quick: true).conversations.map(\.bot.color) + [Bot.Face.picture(green).color]
        #expect(Set(colors.map { "\($0)" }).count == 5)
        for color in colors { #expect(color != .gray && color.takesDarkWords) }
    }

    /// All sixteen in each mood, to look at, and none of them looks asleep as it does awake.
    @Test func theDrawnFacesAreDrawn() throws {
        func picture(_ view: some View) throws -> UIImage {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return try #require(renderer.uiImage)
        }
        #expect(Drawing.all.count == 16)
        let moods: [Pose.Mood] = [.sleeps, .awake, .thinks, .works, .needsYou]
        let sheet = try picture(VStack(spacing: 2) { ForEach(0..<moods.count, id: \.self) { mood in
            HStack(spacing: 2) { ForEach(Drawing.all) { DrawnFace(drawing: $0, mood: moods[mood]).frame(width: 60, height: 60) } }
        } })
        Attachment.record(try #require(sheet.pngData()), named: "drawn faces.png")
        for drawing in Drawing.all {
            let asleep = try picture(DrawnFace(drawing: drawing, mood: .sleeps).frame(width: 60, height: 60))
            let awake = try picture(DrawnFace(drawing: drawing, mood: .awake).frame(width: 60, height: 60))
            #expect(drawing.id == "balloon" || asleep.pngData() != awake.pngData(), "\(drawing.id)")
        }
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
