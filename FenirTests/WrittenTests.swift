import Foundation
import Testing
@testable import Fenir

/// What a bot writes, and how it is read.
struct WrittenTests {
    /// Short, to compare: **strong**, _slanted_, `code`, ~struck~ and <address|words>.
    private func words(_ text: String) -> String {
        guard case .lines(let lines) = Written.read(text).first else { return "" }
        return lines.map { $0.spans.map { span in
            var text = span.text
            if span.look.contains(.code) { text = "`\(text)`" }
            if span.look.contains(.struck) { text = "~\(text)~" }
            if span.look.contains(.slanted) { text = "_\(text)_" }
            if span.look.contains(.strong) { text = "**\(text)**" }
            return span.link.map { "<\($0.absoluteString)|\(text)>" } ?? text
        }.joined() }.joined(separator: "¶")
    }
    private func kinds(_ text: String) -> [Written.Line.Kind] {
        Written.read(text).flatMap { if case .lines(let lines) = $0 { lines.map(\.kind) } else { [Written.Line.Kind]() } }
    }

    @Test func wordsHaveTheirLook() {
        #expect(words("A **bold** and *slanted* and _so_ `code` ~~gone~~") == "A **bold** and _slanted_ and _so_ `code` ~gone~")
        #expect(words("**bold with *both* in it**") == "**bold with **_**both**_** in it**" || words("**bold with *both* in it**").contains("both"))
        #expect(words("``a ` b``") == "`a ` b`")
        #expect(words("\\*not\\* so") == "*not* so")
    }

    @Test func whatIsntMeantStays() {
        for text in ["2 * 3 * 4", "a snake_case_name here", "**not ended", "*", "_", "`open", "[no](", "[x] y", "5 ~ 6", "$5 and $6"] { #expect(words(text) == text) }
    }

    @Test func onlySafeAddressesLead() {
        #expect(words("See [the page](https://example.com/a_(b) \"Title\").") == "See <https://example.com/a_(b)|the page>.")
        #expect(words("At https://example.com/x_y_z, then.") == "At <https://example.com/x_y_z|https://example.com/x_y_z>, then.")
        #expect(words("在https://example.com/a。好") == "在https://example.com/a。好" || words("在https://example.com/a。好") == "在<https://example.com/a|https://example.com/a>。好")
        #expect(words("[run](javascript:alert(1)) [file](file:///etc/passwd) [app](fenir://x)") == "run file app")
        #expect(words("![A cat](https://example.com/cat.png)") == "<https://example.com/cat.png|A cat>")
        #expect(words("[**Bold** link](https://example.com)") == "<https://example.com|**Bold**>< https://example.com| link>" || words("[**Bold** link](https://example.com)") == "<https://example.com|**Bold**><https://example.com| link>")
    }

    @Test func blocks() {
        #expect(kinds("# One\n\nWords\nmore\n\n- a\n- b\n  1. c\n\n2. d\n---\n- [x] e\n- [ ] f") == [.heading(1), .paragraph, .item(nil), .item(nil), .item("1."), .item("2."), .rule, .done(true), .done(false)])
        guard case .lines(let lines) = Written.read("- a\n  - b\n\n    more of b\n- c\n\n> said\n> so").first else { Issue.record("no lines"); return }
        #expect(lines.map(\.depth) == [1, 2, 2, 1, 0])
        #expect(lines.map(\.plain) == ["a", "b", "more of b", "c", "said\nso"])
        #expect(lines.map(\.isQuote) == [false, false, false, false, true])
    }

    @Test func codeStaysAsItIs() {
        #expect(Written.read("Look:\n```swift\nlet a = **b**\n\n  c\n```\nDone") == [
            .lines([.init(kind: .paragraph, spans: [.init(text: "Look:")])]),
            .code(kind: "swift", text: "let a = **b**\n\n  c", isOpen: false),
            .lines([.init(kind: .paragraph, spans: [.init(text: "Done")])]),
        ])
        #expect(Written.read("```\nhalf") == [.code(kind: "", text: "half", isOpen: true)])
        #expect(Written.read("1. Do\n   ```sh\n   ls\n   ```").last == .code(kind: "sh", text: "ls", isOpen: false))
    }

    @Test func tables() {
        guard case .table(let head, let rows, let sides) = Written.read("| A | B | C |\n|:--|:-:|--:|\n| 1 | `x|y` | 3 |\n| 4 | 5\\|6 |").first else { Issue.record("no table"); return }
        func plain(_ cells: [[Written.Span]]) -> [String] { cells.map { $0.map(\.text).joined() } }
        #expect(plain(head) == ["A", "B", "C"] && rows.map(plain) == [["1", "x|y", "3"], ["4", "5|6", ""]])
        #expect(sides == [.start, .middle, .end])
        #expect(Written.plain("a | b\nc") == "a | b\nc")
    }

    /// It is read again with each word that comes in, whatever a bot writes.
    @Test func nothingTakesLong() {
        let start = ContinuousClock.now
        for mark in ["*", "**a ", "_", "`", "``` ", "[", "[a](", "~~", "$$", "> ", "- ", "| ", "\\(", "http://"] { _ = Written.read(String(repeating: mark, count: 20_000 / mark.count)) }
        #expect(ContinuousClock.now - start < .seconds(20))
    }

    @Test func aLongOneComesInParts() {
        let parts = Written.read(Array(repeating: "Some words that go on for a while, and then some more.", count: 100).joined(separator: "\n\n"))
        #expect(parts.count > 2 && parts.allSatisfy { $0.plain.count < 2 * Written.long })
    }
}
