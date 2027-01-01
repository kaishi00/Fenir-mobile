import SwiftUI
import UIKit

extension NSAttributedString.Key {
    /// Where words lead. The system's own key would bring its own colors.
    static let leads = NSAttributedString.Key("fenir.leads")
}

/// What a bot wrote, set in a width: its parts one under the other, each as tall as it is drawn.
@MainActor final class AnswerBody {
    struct Part {
        let part: Written
        /// Nil for one that is drawn in SwiftUI.
        let words: NSAttributedString?
        let y: CGFloat, height: CGFloat
    }
    static let gap: CGFloat = 14

    let parts: [Part]
    let height: CGFloat
    /// Without any signs, as it is read aloud.
    let plain: String

    private final class Setting { let words: NSAttributedString?, height: CGFloat; init(_ words: NSAttributedString?, _ height: CGFloat) { (self.words, self.height) = (words, height) } }
    /// While an answer comes in, all but its last part are the same again.
    private static let known: NSCache<NSString, Setting> = { let all = NSCache<NSString, Setting>(); all.countLimit = 600; return all }()
    private static let bodies: NSCache<NSString, AnswerBody> = { let all = NSCache<NSString, AnswerBody>(); all.countLimit = 60; return all }()

    static func of(_ text: String, in setting: TranscriptText, width: CGFloat) -> AnswerBody {
        let key = "\(width) \(setting.traits.preferredContentSizeCategory.rawValue) \(text)" as NSString
        if let body = bodies.object(forKey: key) { return body }
        let body = AnswerBody(text, setting, width)
        bodies.setObject(body, forKey: key)
        return body
    }

    private init(_ text: String, _ setting: TranscriptText, _ width: CGFloat) {
        let all = Written.read(text)
        var y: CGFloat = 0, parts: [Part] = []
        for part in all {
            let set = Self.set(part, setting, width)
            parts.append(Part(part: part, words: set.words, y: y, height: set.height))
            y += set.height + Self.gap
        }
        self.parts = parts
        height = parts.last.map { $0.y + $0.height } ?? 0
        plain = all.map(\.plain).joined(separator: "\n")
    }

    private static func set(_ part: Written, _ setting: TranscriptText, _ width: CGFloat) -> Setting {
        // Its description has all that is in it.
        let key = "\(width) \(setting.traits.preferredContentSizeCategory.rawValue) \(part)" as NSString
        if let set = known.object(forKey: key) { return set }
        let set: Setting
        if case .lines(let lines) = part {
            let words = setting.set(lines)
            set = Setting(words, TranscriptText.size(words, width: width).height)
        } else {
            let measure = UIHostingController(rootView: WrittenPart(part: part).environment(\.dynamicTypeSize, DynamicTypeSize(setting.traits.preferredContentSizeCategory) ?? .large))
            measure.safeAreaRegions = []
            set = Setting(nil, ceil(measure.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height))
        }
        known.setObject(set, forKey: key)
        return set
    }
}

extension TranscriptText {
    /// Paragraphs, headings, lists and quotes as one text.
    func set(_ lines: [Written.Line]) -> NSAttributedString {
        let all = NSMutableAttributedString(), step = UIFontMetrics(forTextStyle: .body).scaledValue(for: 22, compatibleWith: traits)
        for (at, line) in lines.enumerated() {
            let style = NSMutableParagraphStyle(), isLast = at == lines.count - 1
            let inset = CGFloat(line.depth) * step + (line.isQuote ? step * 0.7 : 0)
            style.lineSpacing = 3
            style.firstLineHeadIndent = inset
            style.headIndent = inset
            // It has its own direction, whatever the app is read in.
            let plain = line.plain
            if plain.contains(where: \.isLetter) { style.baseWritingDirection = plain.startsAtTheRight ? .rightToLeft : .leftToRight }
            var size: CGFloat = 17, face = Lettering.Face.text, mark = ""
            switch line.kind {
            case .paragraph: style.paragraphSpacing = 11
            case .heading(let level):
                face = level < 3 ? .display : .strong
                size = level == 1 ? 23 : level == 2 ? 20 : 17
                style.paragraphSpacing = 6
                if at > 0 { style.paragraphSpacingBefore = 8 }
            case .item(let number): mark = number ?? "•"
            case .done(let done): mark = done ? "✓" : "○"
            case .rule:
                style.alignment = .center
                style.paragraphSpacing = 11
            }
            let font = Lettering.ui(face, size, for: traits), color = line.isQuote ? Look.quiet : Look.ink
            var plainLook: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
            if !mark.isEmpty {
                style.firstLineHeadIndent = max(0, inset - step)
                style.tabStops = [NSTextTab(textAlignment: .natural, location: inset)]
                style.defaultTabInterval = step
                // Items stand closer together than paragraphs, and the last one leaves more room.
                let next = isLast ? nil : lines[at + 1]
                style.paragraphSpacing = next.map { $0.depth == 0 ? 11 : 6 } ?? 0
                plainLook[.paragraphStyle] = style
                all.append(NSAttributedString(string: "\(mark)\t", attributes: plainLook.merging([.foregroundColor: Look.quiet]) { $1 }))
            }
            if line.kind == .rule { all.append(NSAttributedString(string: "·  ·  ·", attributes: plainLook.merging([.foregroundColor: Look.quiet]) { $1 })) }
            for span in line.spans { all.append(set(span, plainLook, size: size, face: face)) }
            if !isLast { all.append(NSAttributedString(string: "\n", attributes: plainLook)) }
        }
        return all
    }

    private func set(_ span: Written.Span, _ line: [NSAttributedString.Key: Any], size: CGFloat, face: Lettering.Face) -> NSAttributedString {
        var look = line
        if span.look.contains(.code) {
            look[.font] = Lettering.ui(.mono, size - 1.5, for: traits)
            look[.backgroundColor] = Look.raised
        } else if span.look.contains(.strong), face == .text { look[.font] = Lettering.ui(.strong, size, for: traits) }
        // The letters have no slanted ones of their own here.
        if span.look.contains(.slanted) { look[.obliqueness] = 0.16 }
        if span.look.contains(.struck) { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link = span.link {
            look[.leads] = link
            look[.foregroundColor] = UIColor(Color.turn)
            look[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        // A line that was broken is no new paragraph.
        return NSAttributedString(string: span.text.replacing("\n", with: "\u{2028}"), attributes: look)
    }
}

/// Words whose links can be pressed.
final class WordsLabel: UILabel, UIGestureRecognizerDelegate {
    override init(frame: CGRect) {
        super.init(frame: frame)
        numberOfLines = 0
        isUserInteractionEnabled = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(pressed))
        tap.delegate = self
        addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer.view === self && recognizer is UITapGestureRecognizer ? link(at: recognizer.location(in: self)) != nil : super.gestureRecognizerShouldBegin(recognizer)
    }

    @objc private func pressed(_ tap: UITapGestureRecognizer) {
        if let link = link(at: tap.location(in: self)) { UIApplication.shared.open(link) }
    }

    func link(at point: CGPoint) -> URL? {
        guard let words = attributedText, words.length > 0 else { return nil }
        let storage = NSTextStorage(attributedString: words), manager = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        let glyph = manager.glyphIndex(for: point, in: container)
        // A finger is wider than a letter.
        guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -8, dy: -8).contains(point) else { return nil }
        return words.attribute(.leads, at: manager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }
}

/// A part of an answer that isn't just words.
struct WrittenPart: View {
    let part: Written

    var body: some View {
        switch part {
        case .code(let kind, let text, _): CodeBlock(kind: kind, text: text)
        case .table(let head, let rows, let sides): WrittenTable(head: head, rows: rows, sides: sides)
        case .lines: EmptyView()
        }
    }
}

/// Code as it was written. Long lines go on beyond the edge, and a finger moves them.
struct CodeBlock: View {
    let kind: String
    let text: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: kind).font(.fenir(.medium, 13.5)).foregroundStyle(Color.quiet)
                Spacer()
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 14)).foregroundStyle(Color.quiet)
                        .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 40).contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityLabel("Copy the code")
            }
            .padding(.leading, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: text.isEmpty ? " " : text).font(.fenir(.mono, 14)).foregroundStyle(Color.ink).lineSpacing(3)
                    .fixedSize().padding(.horizontal, 14).padding(.bottom, 14)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 5, bottomTrailingRadius: 16, topTrailingRadius: 5))
        .clipShape(.rect(cornerRadius: 16))
        // Code is read from the left everywhere.
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// A table as wide as it has to be. What doesn't fit goes on beyond the edge.
struct WrittenTable: View {
    let head: [[Written.Span]]
    let rows: [[[Written.Span]]]
    let sides: [Written.Side]

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        // Each column has its width before anything is drawn. Left to the grid, a cell can get the height of fewer lines than it has.
        let widths = widths
        ScrollView(.horizontal, showsIndicators: false) { grid(widths) }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    /// As wide as its longest cell in one line, up to where lines get hard to read.
    private var widths: [CGFloat] {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let most = UIFontMetrics(forTextStyle: .body).scaledValue(for: 230, compatibleWith: traits)
        return head.indices.map { at in
            let cells = [Self.width(head[at], isHead: true, traits)] + rows.compactMap { $0.indices.contains(at) ? Self.width($0[at], isHead: false, traits) : nil }
            return min(most, cells.max() ?? 0)
        }
    }

    private static func width(_ spans: [Written.Span], isHead: Bool, _ traits: UITraitCollection) -> CGFloat {
        let all = NSMutableAttributedString()
        for span in spans {
            let font = span.look.contains(.code) ? Lettering.ui(.mono, 14, for: traits) : span.look.contains(.strong) ? Lettering.ui(.strong, 15, for: traits) : Lettering.ui(isHead ? .medium : .text, isHead ? 13.5 : 15, for: traits)
            all.append(NSAttributedString(string: span.text, attributes: [.font: font]))
        }
        // Numbers all get the room of the widest one.
        let digits = spans.reduce(0) { $0 + $1.text.count(where: \.isNumber) }
        return ceil(all.size().width) + 2 + CGFloat(digits)
    }

    private func grid(_ widths: [CGFloat]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 0) {
            row(head, widths, isHead: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                Rectangle().fill(Color.edge.opacity(0.35)).frame(height: 1).gridCellUnsizedAxes(.horizontal).accessibilityHidden(true)
                row(cells, widths, isHead: false)
            }
        }
    }

    private func row(_ cells: [[Written.Span]], _ widths: [CGFloat], isHead: Bool) -> some View {
        GridRow {
            ForEach(Array(cells.enumerated()), id: \.offset) { at, cell in
                let side = sides.indices.contains(at) ? sides[at] : .start
                Text(Self.words(cell))
                    .font(.fenir(isHead ? .medium : .text, isHead ? 13.5 : 15))
                    .foregroundStyle(isHead ? Color.quiet : .ink)
                    .tint(.turn)
                    .monospacedDigit()
                    .multilineTextAlignment(side == .start ? .leading : side == .middle ? .center : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: widths.indices.contains(at) ? widths[at] : nil, alignment: side == .start ? .leading : side == .middle ? .center : .trailing)
                    .gridColumnAlignment(side == .start ? .leading : side == .middle ? .center : .trailing)
                    .padding(.vertical, 9)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private static func words(_ spans: [Written.Span]) -> AttributedString {
        spans.reduce(into: AttributedString()) { all, span in
            var words = AttributedString(span.text)
            if span.look.contains(.code) { words.font = .fenir(.mono, 14) } else if span.look.contains(.strong) { words.font = .fenir(.strong, 15) }
            if span.look.contains(.struck) { words.strikethroughStyle = .single }
            words.link = span.link
            all += words
        }
    }
}
