import SwiftUI
import Testing
import UIKit
@testable import Fenir

/// What a bot wrote, as it is drawn.
@MainActor struct AnswerTests {
    private static let text = """
    ## Two ways to do it
    The **first** is *quick*, the second is ~~slow~~ thorough. See [the manual](https://example.com/manual) and run `fenir status`.

    1. Close the valve
       - by hand
       - or with a key
    2. Wait ten minutes

    > It said so on the box.

    - [x] Ordered
    - [ ] Paid

    ```swift
    let pressure = gauge.read()   // it goes on far beyond the edge of a phone, and a finger moves it
    print(pressure)
    ```

    | Pump | Noise | Price |
    |:--|:-:|--:|
    | Fjell 8 | 46 dB | 7,900 |
    | **Nordwand** Compact | 51 dB | 6,450 |

    שלום, מה שלומך היום?

    ---

    That is *all*.
    """

    private func cell(_ answer: Answer, _ bot: Bot, width: CGFloat, size: UIContentSizeCategory) -> (AnswerCell, UIWindow, TranscriptText) {
        let text = TranscriptText(traits: UITraitCollection(preferredContentSizeCategory: size))
        let height = AnswerBody.of(answer.text, in: text, width: width).height + 80
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width + 32, height: height + 32))
        // Without a screen nothing of it is drawn.
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.traitOverrides.preferredContentSizeCategory = size
        window.backgroundColor = Look.page
        let cell = AnswerCell(frame: CGRect(x: 16, y: 16, width: width, height: height))
        window.addSubview(cell)
        window.isHidden = false
        cell.show(answer, bot: bot, text: text, width: width)
        cell.setNeedsLayout()
        window.layoutIfNeeded()
        return (cell, window, text)
    }

    private func parts(_ cell: AnswerCell) -> [UIView] {
        cell.contentView.subviews.filter { $0 is WordsLabel || $0 is any UIContentView }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func picture(_ window: UIWindow, _ name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        Attachment.record(try #require(image.pngData()), named: "\(name).png")
    }

    @Test(arguments: [UIContentSizeCategory.large, .accessibilityLarge]) func everyPartHasItsRoom(size: UIContentSizeCategory) async throws {
        let bot = MadeUp.household(now: .now, quick: true).conversations[0].bot
        let (cell, window, _) = cell(Answer(text: Self.text), bot, width: 361, size: size)
        try await Task.sleep(for: .milliseconds(300))
        try picture(window, "a formatted answer \(size.rawValue)")
        let views = parts(cell)
        #expect(views.count == 4)
        for (one, next) in zip(views, views.dropFirst()) { #expect(one.frame.maxY < next.frame.minY) }
        for case let label as WordsLabel in views {
            #expect(label.sizeThatFits(CGSize(width: 361, height: CGFloat.greatestFiniteMagnitude)).height <= label.bounds.height + 1)
        }
        // Each row of the table is as tall as it needs, so its last one is whole.
        let table = WrittenTable(head: [[.init(text: "Pump")]], rows: [[[.init(text: "Nordwand", look: .strong), .init(text: " Compact")]]], sides: [.start])
        let one = UIHostingController(rootView: table.environment(\.dynamicTypeSize, DynamicTypeSize(size) ?? .large))
        let short = UIHostingController(rootView: WrittenTable(head: table.head, rows: [[[.init(text: "N")]]], sides: [.start]).environment(\.dynamicTypeSize, DynamicTypeSize(size) ?? .large))
        let room = CGSize(width: 361, height: CGFloat.greatestFiniteMagnitude)
        #expect(one.sizeThatFits(in: room).height == short.sizeThatFits(in: room).height)
        // What is read aloud has no signs in it, and links and code can be reached.
        #expect(cell.accessibilityLabel?.contains("**") == false && cell.accessibilityLabel?.contains("The first is quick") == true)
        #expect(cell.accessibilityCustomActions?.map(\.name) == ["Open the manual", "Copy the code"])
    }

    /// Word by word, it ends as it is when it's opened later.
    @Test func itComesInAsItStays() async throws {
        let bot = MadeUp.household(now: .now, quick: true).conversations[0].bot
        let (grown, _, text) = cell(Answer(text: "", state: .thinking), bot, width: 361, size: .large)
        var end = Self.text.startIndex
        while end < Self.text.endIndex {
            end = Self.text.index(end, offsetBy: 7, limitedBy: Self.text.endIndex) ?? Self.text.endIndex
            grown.write(Answer(text: String(Self.text[..<end]), state: .writing), text: text, width: 361)
        }
        grown.write(Answer(text: Self.text), text: text, width: 361)
        grown.setNeedsLayout()
        grown.layoutIfNeeded()
        let (whole, _, _) = cell(Answer(text: Self.text), bot, width: 361, size: .large)
        // The note that it was thinking goes with the first words.
        for _ in 0..<40 where parts(grown).count > parts(whole).count { try await Task.sleep(for: .milliseconds(50)) }
        #expect(parts(grown).map(\.frame.height) == parts(whole).map(\.frame.height))
        #expect(parts(grown).compactMap { ($0 as? WordsLabel)?.attributedText?.string } == parts(whole).compactMap { ($0 as? WordsLabel)?.attributedText?.string })
    }

    @Test func aLinkIsWhereItStands() throws {
        let bot = MadeUp.household(now: .now, quick: true).conversations[0].bot
        let (cell, _, _) = cell(Answer(text: "[Here](https://example.com/a) and then nothing that leads anywhere."), bot, width: 361, size: .large)
        let label = try #require(parts(cell).first as? WordsLabel)
        #expect(label.link(at: CGPoint(x: 15, y: 10)) == URL(string: "https://example.com/a"))
        #expect(label.link(at: CGPoint(x: 200, y: 10)) == nil)
    }
}
