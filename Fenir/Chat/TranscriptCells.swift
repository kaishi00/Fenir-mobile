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
///
/// The words are there twice, in the color they had in the message box and in the one they have on the bubble.
/// The bubble and the second pour in over the first, so each letter changes exactly at the edge.
final class MineCell: UICollectionViewCell {
    static let name = "mine"
    let bubble = UIView()
    private let plain = UILabel()
    private let poured = UIView()
    private let shape = CAShapeLayer()
    private let label = UILabel()
    private let spoken = UILabel()
    private var insets = UIEdgeInsets.zero
    private var bubbleSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        for label in [plain, label] { label.numberOfLines = 0 }
        plain.isHidden = true
        poured.layer.addSublayer(shape)
        poured.addSubview(label)
        bubble.addSubview(plain)
        bubble.addSubview(poured)
        contentView.addSubview(bubble)
        contentView.addSubview(spoken)
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ mine: Mine, bot: Bot, text: TranscriptText, width: CGFloat) {
        let said = mine.text
        label.attributedText = text.words(said, color: bot.color.uiWords)
        plain.attributedText = text.words(said, color: Look.ink)
        insets = text.bubbleInsets
        bubbleSize = text.bubble(said, width: width)
        shape.fillColor = bot.color.ui.cgColor
        spoken.attributedText = mine.below.map(text.small)
        spoken.textAlignment = way > 0 ? .right : .left
        spoken.isHidden = mine.below == nil
        accessibilityLabel = mine.spokenSeconds == nil ? String(localized: "You: \(said)") : String(localized: "You: \(said), spoken")
        accessibilityValue = mine.state == .sent ? nil : mine.below
        setNeedsLayout()
    }

    nonisolated static func spoken(_ seconds: Int) -> String {
        String(localized: "Spoken, \(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))")
    }

    /// The words set off from the message box. The color comes from the corner by the send button.
    func leave() {
        layoutIfNeeded()
        plain.isHidden = false
        let mask = CAShapeLayer(), corner = CGPoint(x: way > 0 ? bubbleSize.width : 0, y: bubbleSize.height)
        func circle(_ radius: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: corner.x - radius, y: corner.y - radius, width: radius * 2, height: radius * 2), transform: nil)
        }
        mask.path = circle(hypot(bubbleSize.width, bubbleSize.height) + 2)
        poured.layer.mask = mask
        let pour = CABasicAnimation(keyPath: "path")
        pour.fromValue = circle(0.5)
        pour.duration = 0.34
        pour.beginTime = CACurrentMediaTime() + 0.05
        pour.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.1, 0.3, 1)
        pour.fillMode = .backwards
        mask.add(pour, forKey: "pour")
        spoken.alpha = 0
        UIView.animate(withDuration: 0.24, delay: Flight.time) { self.spoken.alpha = 1 }
    }

    func land() {
        bubble.transform = .identity
        poured.layer.mask = nil
        plain.isHidden = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        // Bounds and center, because the bubble may be on its way here from the message box.
        bubble.bounds = CGRect(origin: .zero, size: bubbleSize)
        bubble.center = CGPoint(x: way > 0 ? width - bubbleSize.width / 2 : bubbleSize.width / 2, y: bubbleSize.height / 2)
        poured.frame = bubble.bounds
        label.frame = bubble.bounds.inset(by: insets)
        plain.frame = label.frame
        spoken.frame = CGRect(x: 0, y: bubbleSize.height + 4, width: width, height: max(0, contentView.bounds.height - bubbleSize.height - 4))
        // A path doesn't turn around by itself.
        shape.path = UnevenRoundedRectangle(topLeadingRadius: way > 0 ? 20 : 5, bottomLeadingRadius: 20, bottomTrailingRadius: 20, topTrailingRadius: way > 0 ? 5 : 20)
            .path(in: bubble.bounds).cgPath
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        land()
        spoken.layer.removeAllAnimations()
        spoken.alpha = 1
    }
}

/// An answer. Its bot's face comes up, gets small with the first word and walks under the words until it is done.
/// New words come in the bot's color and settle. Only this cell is drawn again for them.
final class AnswerCell: UICollectionViewCell {
    static let name = "answer"
    static let big: CGFloat = 64, small: CGFloat = 34, under: CGFloat = 8
    /// How tall an answer is while its face is there.
    static func height(words: CGFloat) -> CGFloat { words == 0 ? big : words + under + small }

    private let label = UILabel()
    /// What was done for it, in one line above the answer.
    private let short = UILabel()
    static func above(_ short: NSAttributedString?) -> CGFloat { short.map { ceil($0.size().height) + under } ?? 0 }
    private let work = WorkState()
    /// Where the face is, moved a little with each picture. Its entrance and exit are inside it.
    private let face = UIView()
    private var picture: UIView?
    private var note: UIView?
    private var faceY: CGFloat = 0
    private var faceSize = AnswerCell.big
    private var bot: Bot?
    private var words = NSMutableAttributedString()
    private var fresh: [(range: NSRange, born: CFTimeInterval)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.numberOfLines = 0
        contentView.addSubview(label)
        contentView.addSubview(short)
        face.layer.anchorPoint = .zero
        face.bounds = CGRect(x: 0, y: 0, width: Self.big, height: Self.big)
        contentView.addSubview(face)
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ answer: Answer, bot: Bot, text: TranscriptText) {
        self.bot = bot
        words = text.words(answer.text, color: Look.ink)
        fresh = []
        label.attributedText = words
        describe(answer)
        short.attributedText = answer.workInShort.map(text.small)
        work.show(answer)
        work.isOver = false
        dropFace()
        if answer.state != .done {
            let picture = UIHostingConfiguration { Avatar(bot: bot, size: Self.big, activity: answer.state == .thinking ? .thinks : .writes) }
                .margins(.all, 0).makeContentView()
            picture.frame = face.bounds
            face.addSubview(picture)
            self.picture = picture
        }
        if answer.state == .thinking {
            let note = UIHostingConfiguration { [work] in WorkNote(state: work) }.margins(.all, 0).makeContentView()
            contentView.addSubview(note)
            self.note = note
        }
        setNeedsLayout()
        layoutIfNeeded()
        faceY = restY
        faceSize = answer.state == .writing ? Self.small : Self.big
        placeFace()
    }

    private func describe(_ answer: Answer) {
        accessibilityLabel = answer.state == .thinking ? String(localized: "\(bot?.name ?? "") is thinking") : "\(bot?.name ?? ""): \(answer.text)"
    }

    private func dropFace() {
        picture?.removeFromSuperview()
        note?.removeFromSuperview()
        picture = nil
        note = nil
    }

    /// The bot does the next thing.
    func work(on answer: Answer) {
        work.show(answer)
        accessibilityLabel = "\(bot?.name ?? ""): \(answer.waitsFor ?? (answer.isBetweenSteps ? nil : answer.steps.last?.purpose) ?? String(localized: .thinking))"
    }

    /// The text grew, or is done. What wasn't there before comes up.
    func write(_ answer: Answer, text: TranscriptText) {
        let before = words.length
        words = text.words(answer.text, color: Look.ink)
        describe(answer)
        if short.attributedText?.string != answer.workInShort {
            short.attributedText = answer.workInShort.map(text.small)
            short.alpha = 0
            UIView.animate(withDuration: Motion.isCalm ? 0 : 0.24) { self.short.alpha = 1 }
        }
        if words.length > before, !Motion.isCalm {
            fresh.append((NSRange(location: before, length: words.length - before), CACurrentMediaTime()))
        }
        color(at: CACurrentMediaTime())
        setNeedsLayout()
        layoutIfNeeded()
        if let note {
            self.note = nil
            work.isOver = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { note.removeFromSuperview() }
        }
        if answer.state == .done { leave() }
        if Motion.isCalm {
            faceY = restY
            faceSize = Self.small
            placeFace()
        }
    }

    private func leave() {
        guard let picture else { return }
        self.picture = nil
        guard !Motion.isCalm else {
            picture.removeFromSuperview()
            return
        }
        let away = UIViewPropertyAnimator(duration: 0.2, controlPoint1: CGPoint(x: 0.5, y: 0), controlPoint2: CGPoint(x: 0.8, y: 0.4)) {
            picture.transform = CGAffineTransform(translationX: 0, y: -8 * Self.big / Self.small).scaledBy(x: 0.3, y: 0.3)
            picture.alpha = 0
        }
        away.addCompletion { _ in picture.removeFromSuperview() }
        away.startAnimation()
    }

    /// Up from behind the message box, or from where the face was under an answer that was interrupted.
    func enter(from before: CGPoint?) {
        guard let picture, !Motion.isCalm else { return }
        if let before {
            faceY = convert(before, from: nil).y
            faceSize = Self.small
            placeFace()
        } else {
            picture.alpha = 0
            picture.transform = CGAffineTransform(translationX: 0, y: 56).scaledBy(x: 0.5, y: 0.5)
            Motion.animate(0.4, delay: 0.23, bounce: 0.3) {
                picture.alpha = 1
                picture.transform = .identity
            }
        }
        note?.alpha = 0
        note?.transform = CGAffineTransform(translationX: -8 * way, y: 0)
        Motion.animate(0.24, delay: 0.43) { [note] in
            note?.alpha = 1
            note?.transform = .identity
        }
    }

    /// Where the face is now, in the window. Nil when there is none.
    var facePlace: CGPoint? { picture == nil ? nil : convert(CGPoint(x: faceX, y: faceY), to: nil) }

    private var restY: CGFloat { words.length == 0 ? 0 : label.frame.maxY + Self.under }

    /// It stands where the lines begin.
    private var faceX: CGFloat { way > 0 ? 0 : contentView.bounds.width - faceSize }

    private func placeFace() {
        face.transform = CGAffineTransform(translationX: faceX, y: faceY).scaledBy(x: faceSize / Self.big, y: faceSize / Self.big)
    }

    /// One picture further. Returns whether there is more to come.
    func tick(at time: CFTimeInterval, passed: CFTimeInterval) -> Bool {
        var more = color(at: time)
        guard picture != nil else { return more }
        let y = restY - faceY, size = (words.length == 0 ? Self.big : Self.small) - faceSize
        if abs(y) > 0.2 || abs(size) > 0.2 {
            faceY += y * (1 - exp(-passed / (words.length == 0 ? 0.1 : 0.05)))
            faceSize += size * (1 - exp(-passed / 0.085))
            more = true
        } else {
            faceY += y
            faceSize += size
        }
        placeFace()
        return more
    }

    /// A word fades in in the bot's color, and settles into the color of the text.
    @discardableResult private func color(at time: CFTimeInterval) -> Bool {
        let shown = NSMutableAttributedString(attributedString: words)
        let ink = Look.ink.resolvedColor(with: traitCollection), start = bot?.color.ui ?? ink
        for word in fresh {
            let age = time - word.born
            shown.addAttribute(.foregroundColor, value: start.mixed(with: ink, by: (age - 0.24) / 0.66).withAlphaComponent(min(1, max(0, age / 0.24))), range: word.range)
        }
        if !fresh.isEmpty || label.attributedText != words { label.attributedText = shown }
        guard !fresh.isEmpty else { return false }
        fresh.removeAll { time - $0.born >= 0.9 }
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let above = Self.above(short.attributedText)
        short.frame = CGRect(x: 0, y: 0, width: width, height: max(0, above - Self.under))
        label.frame = CGRect(x: 0, y: above, width: width, height: words.length == 0 ? 0 : TranscriptText.size(words, width: width).height)
        if let note {
            note.bounds = CGRect(x: 0, y: 0, width: max(0, width - Self.big - 12), height: Self.big)
            let middle = Self.big + 12 + note.bounds.width / 2
            note.center = CGPoint(x: way > 0 ? middle : width - middle, y: Self.big / 2)
        }
        if picture != nil { placeFace() }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        dropFace()
    }
}

private extension UIColor {
    func mixed(with other: UIColor, by share: CGFloat) -> UIColor {
        var a = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0)), b = a
        getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        other.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        let t = min(1, max(0, share))
        return UIColor(red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t, alpha: 1)
    }
}

/// What someone can press in a transcript.
enum RowAction {
    case decide(Decision), askAgain, tryAgain, edit
}

/// Everything in a transcript that isn't just words is drawn in SwiftUI.
struct RowCard: View {
    let kind: TranscriptRow.Kind
    let bot: Bot
    var act: (RowAction) -> Void = { _ in }

    var body: some View {
        switch kind {
        case .table(let rows):
            ComparisonTable(rows: rows)
        case .gauge(let gauge):
            GaugeCard(gauge: gauge)
        case .waiting(let message):
            WaitingCard(message: message, bot: bot) { act(.decide($0)) }
                .foregroundStyle(Color.ink)
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.raised, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 5))
        case .decided(let decided):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: decided.allowed ? "checkmark" : "square.fill").imageScale(.small).foregroundStyle(decided.allowed ? Color.ink : .quiet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: decided.title)
                    Text(verbatim: decided.words).foregroundStyle(Color.ink)
                }
            }
            .font(.fenir(.text, 15))
            .foregroundStyle(Color.quiet)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .ended(let end):
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: end.title).font(.fenir(.strong, 15)).foregroundStyle(Color.ink)
                    if let why = end.why { Text(verbatim: why).font(.fenir(.text, 15)).foregroundStyle(Color.quiet) }
                }
                .accessibilityElement(children: .combine)
                if end.canAskAgain { CardButton(title: Text("Ask again"), bot: bot, atHome: false) { act(.askAgain) } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .refused(let why):
            VStack(alignment: .trailing, spacing: 10) {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("This wasn’t sent.").font(.fenir(.strong, 15)).foregroundStyle(Color.ink)
                    Text(verbatim: why).font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                }
                .multilineTextAlignment(.trailing)
                .accessibilityElement(children: .combine)
                HStack(spacing: 8) {
                    CardButton(title: Text(.editMessage), bot: bot, atHome: false) { act(.edit) }
                    CardButton(title: Text("Try again"), bot: bot, atHome: false, main: true) { act(.tryAgain) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .files(let names):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Label { Text(verbatim: name) } icon: { Image(systemName: "doc") }
                }
            }
            .font(.fenir(.medium, 15))
            .foregroundStyle(Color.quiet)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .note(let note):
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: note.title).font(.fenir(.strong, 16)).foregroundStyle(Color.ink)
                if let about = note.about { Text(verbatim: about).font(.fenir(.text, 14)).foregroundStyle(Color.quiet) }
                if !note.text.isEmpty { Text(verbatim: note.text).font(.fenir(.text, 17)).foregroundStyle(Color.ink).lineSpacing(3).padding(.top, 5) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .time, .mine, .answer:
            EmptyView()
        }
    }
}
