import SwiftUI
import UIKit

/// A day and time, or another short line.
final class LineCell: UICollectionViewCell {
    static let name = "line"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.numberOfLines = 0
        contentView.addSubview(label)
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ text: NSAttributedString) {
        label.attributedText = text
        label.textAlignment = .center
        accessibilityLabel = text.string
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
    }
}

/// What the person said, in the color of the bot's place.
final class MineCell: UICollectionViewCell {
    static let name = "mine"
    let bubble = UIView()
    private let shape = CAShapeLayer()
    private let label = UILabel()
    private let spoken = UILabel()
    private var insets = UIEdgeInsets.zero
    private var bubbleSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.numberOfLines = 0
        bubble.layer.addSublayer(shape)
        bubble.addSubview(label)
        spoken.textAlignment = .right
        contentView.addSubview(bubble)
        contentView.addSubview(spoken)
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ said: String, spokenSeconds: Int?, bot: Bot, text: TranscriptText, width: CGFloat) {
        label.attributedText = text.words(said, color: bot.color.uiWords)
        insets = text.bubbleInsets
        bubbleSize = text.bubble(said, width: width)
        shape.fillColor = bot.color.ui.cgColor
        spoken.attributedText = spokenSeconds.map { text.small(Self.spoken($0)) }
        spoken.isHidden = spokenSeconds == nil
        accessibilityLabel = "You: \(said)" + (spokenSeconds == nil ? "" : ", spoken")
        setNeedsLayout()
    }

    static func spoken(_ seconds: Int) -> String {
        "Spoken, " + Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        // Bounds and center, because the bubble may be on its way here from the message box.
        bubble.bounds = CGRect(origin: .zero, size: bubbleSize)
        bubble.center = CGPoint(x: width - bubbleSize.width / 2, y: bubbleSize.height / 2)
        label.frame = bubble.bounds.inset(by: insets)
        spoken.frame = CGRect(x: 0, y: bubbleSize.height + 4, width: width, height: max(0, contentView.bounds.height - bubbleSize.height - 4))
        shape.path = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 20, topTrailingRadius: 5)
            .path(in: bubble.bounds).cgPath
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        bubble.layer.removeAllAnimations()
        bubble.transform = .identity
        bubble.alpha = 1
    }
}

/// An answer. New words fade in, one after the other, and only this label is drawn again for them.
final class AnswerCell: UICollectionViewCell {
    static let name = "answer"
    static let thinkingHeight: CGFloat = 64
    private let label = UILabel()
    private var thinking: UIView?
    private var words = NSMutableAttributedString()
    private var fresh: [(range: NSRange, born: CFTimeInterval)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.numberOfLines = 0
        contentView.addSubview(label)
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ answer: Answer, bot: Bot, text: TranscriptText) {
        words = text.words(answer.text, color: Look.ink)
        fresh = []
        label.attributedText = words
        accessibilityLabel = answer.state == .thinking ? "\(bot.name) is thinking" : "\(bot.name): \(answer.text)"
        thinking?.removeFromSuperview()
        thinking = nil
        if answer.state == .thinking {
            let view = UIHostingConfiguration {
                HStack(alignment: .bottom, spacing: 12) {
                    Avatar(bot: bot, size: 64, activity: .thinks)
                    HStack(spacing: 7) {
                        Sign(activity: .thinks)
                        Text("Thinking").font(.fenir(.text, 14)).foregroundStyle(Color.working)
                    }
                    .padding(.bottom, 3)
                    Spacer(minLength: 0)
                }
            }.margins(.all, 0).makeContentView()
            // It comes and goes at the bot's side, not in the middle of the row.
            view.layer.anchorPoint = CGPoint(x: 0, y: 1)
            contentView.addSubview(view)
            thinking = view
        }
        setNeedsLayout()
    }

    /// The text grew. What wasn't there before fades in.
    func write(_ answer: Answer, bot: Bot, text: TranscriptText) {
        let before = words.length
        words = text.words(answer.text, color: Look.ink)
        accessibilityLabel = "\(bot.name): \(answer.text)"
        if words.length > before, !Motion.isCalm {
            fresh.append((NSRange(location: before, length: words.length - before), CACurrentMediaTime()))
        }
        fade(at: CACurrentMediaTime())
        setNeedsLayout()
        if let view = thinking {
            thinking = nil
            Motion.animate(0.22) {
                view.alpha = 0
                view.transform = CGAffineTransform(translationX: 0, y: -10).scaledBy(x: 0.7, y: 0.7)
            } done: {
                view.removeFromSuperview()
            }
        }
    }

    /// Returns whether a word is still coming up.
    @discardableResult func fade(at time: CFTimeInterval) -> Bool {
        guard !fresh.isEmpty else {
            if label.attributedText?.length != words.length { label.attributedText = words }
            return false
        }
        let shown = NSMutableAttributedString(attributedString: words)
        for word in fresh {
            shown.addAttribute(.foregroundColor, value: Look.ink.resolvedColor(with: traitCollection).withAlphaComponent(min(1, max(0, (time - word.born) / 0.3))), range: word.range)
        }
        label.attributedText = shown
        fresh.removeAll { time - $0.born >= 0.3 }
        return true
    }

    func enter() {
        guard let thinking, !Motion.isCalm else { return }
        thinking.alpha = 0
        thinking.transform = CGAffineTransform(translationX: 0, y: 20).scaledBy(x: 0.5, y: 0.5)
        Motion.animate(0.4, delay: 0.12, bounce: 0.3) {
            thinking.alpha = 1
            thinking.transform = .identity
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = label.sizeThatFits(CGSize(width: contentView.bounds.width, height: .greatestFiniteMagnitude))
        label.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: size.height)
        if let thinking {
            thinking.bounds = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: Self.thinkingHeight)
            thinking.center = CGPoint(x: 0, y: Self.thinkingHeight)
        }
    }
}

/// Everything in a transcript that isn't just words is drawn in SwiftUI.
struct RowCard: View {
    let kind: TranscriptRow.Kind
    let bot: Bot
    var decide: (Int, String, Bool) -> Void = { _, _, _ in }

    var body: some View {
        switch kind {
        case .table(let rows):
            ComparisonTable(rows: rows)
        case .gauge(let gauge):
            GaugeCard(gauge: gauge)
        case .waiting(let message):
            WaitingCard(message: message, bot: bot) { decide(message.id, $0, $1) }
                .foregroundStyle(Color.ink)
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.raised, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 5))
        case .decided(let choice, let stopped):
            HStack(spacing: 10) {
                Image(systemName: stopped ? "square.fill" : "checkmark").imageScale(.small).foregroundStyle(stopped ? Color.quiet : .ink)
                Text("You said: \(choice)")
            }
            .font(.fenir(.text, 15))
            .foregroundStyle(Color.quiet)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .time, .mine, .answer:
            EmptyView()
        }
    }
}
