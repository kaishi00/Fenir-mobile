import SwiftUI
import UIKit

/// One line of a transcript. A message can be several, such as its words and a table.
struct TranscriptRow {
    enum Kind {
        case time(String)
        case mine(Mine)
        case answer(Answer)
        case table([[String]])
        case gauge(Gauge)
        case waiting(Message)
        case decided(Decided)
        case ended(Answer.End)
        case files([Attached], isMine: Bool, below: String?)
        case note(Note)
        case tasks([TaskLine], isOpen: Bool)
        case commands(RanBelow)
        case planning(Planning)
        case reminder(Reminder)
        case refused(String)
        case turn(InQueue)
    }

    let id: String
    let message: String
    let at: Date
    var kind: Kind

    static let tasks = "tasks"
    static let commands = "commands"

    /// A time stands where the talk starts again after an hour or on another day.
    /// `opened`: the answers whose many tasks the person wants to see one by one.
    static func rows(for message: Message, after previous: Date?, opened: Set<String> = []) -> [TranscriptRow] {
        var rows: [TranscriptRow] = []
        func add(_ part: String, _ kind: Kind) {
            rows.append(TranscriptRow(id: "\(message.id)-\(part)", message: message.id, at: message.at, kind: kind))
        }
        let starts = previous.map { message.at.timeIntervalSince($0) >= 3600 || !Calendar.current.isDate($0, inSameDayAs: message.at) } ?? true
        if starts { add("time", .time(Self.time(message.at))) }
        switch message.kind {
        case .mine(let mine):
            // One that is only files needs no empty bubble.
            let hasWords = !mine.shown.isEmpty || mine.files.isEmpty
            if !mine.files.isEmpty { add("files", .files(mine.files, isMine: true, below: hasWords ? nil : mine.below)) }
            if hasWords { add("mine", .mine(mine)) }
            if case .refused(let why) = mine.state { add("refused", .refused(why)) }
            if case .queued(let turn) = mine.state { add("turn", .turn(turn)) }
        case .answer(let answer):
            if !answer.tasks.isEmpty { add(Self.tasks, .tasks(answer.tasks, isOpen: opened.contains(message.id))) }
            add("answer", .answer(answer))
            if let below = RanBelow(answer) { add(Self.commands, .commands(below)) }
            if let table = answer.table { add("table", .table(table)) }
            if let gauge = answer.gauge { add("gauge", .gauge(gauge)) }
            if !answer.files.isEmpty { add("files", .files(answer.files, isMine: false, below: nil)) }
            if let end = answer.end { add("ended", .ended(end)) }
        case .approval, .question:
            add("waiting", .waiting(message))
        case .decided(let decision):
            add("decided", .decided(decision))
        case .note(let note):
            add("note", .note(note))
        case .task(let line):
            add(Self.tasks, .tasks([line], isOpen: false))
        case .planning(let planning):
            add("planning", .planning(planning))
        case .reminder(let reminder):
            add("reminder", .reminder(reminder))
        }
        return rows
    }

    static func time(_ date: Date) -> String { TranscriptTime.of(date) }
}

extension Mine {
    /// Its words, or what it is while they aren't there.
    var shown: String { text.isEmpty && voice != nil ? String(localized: "Voice message") : text }
    var isSpoken: Bool { spokenSeconds != nil || voice != nil }

    /// What stands under it in small.
    var below: String? {
        switch state {
        case .leaving: nil
        case .behind: String(localized: "Waits to be sent")
        case .sending: String(localized: .sending)
        // Why one waits that Fenir has stands below this.
        case .sent, .refused, .queued:
            switch voice {
            case .waits(let done?): String(localized: "Writing out what you said, \((Double(done) / 100).formatted(.percent.precision(.fractionLength(0))))")
            case .waits: String(localized: "Writing out what you said")
            case .nobody: String(localized: "Nobody was heard in it.")
            case .failed(let why): why
            case .done: String(localized: .spoken)
            case nil: spokenSeconds.map(MineCell.spoken)
            }
        case .waits: String(localized: "Waits for the connection")
        case .unsure: String(localized: "Checking whether it arrived")
        }
    }
}

/// How the words of a transcript are set, for measuring and for drawing alike.
@MainActor struct TranscriptText {
    let traits: UITraitCollection
    let bubbleInsets = UIEdgeInsets(top: 10, left: 15, bottom: 10, right: 15)

    func words(_ text: String, color: UIColor) -> NSMutableAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        return NSMutableAttributedString(string: text, attributes: [.font: Lettering.ui(.text, 17, for: traits), .foregroundColor: color, .paragraphStyle: style])
    }

    func small(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Lettering.ui(.medium, 13.5, for: traits), .foregroundColor: Look.quiet])
    }

    static func size(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        let size = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
        return CGSize(width: ceil(size.width) + 1, height: ceil(size.height))
    }

    func bubble(_ text: String, width: CGFloat) -> CGSize {
        let inner = Self.size(words(text, color: Look.ink), width: width * 0.84 - bubbleInsets.left - bubbleInsets.right)
        return CGSize(width: inner.width + bubbleInsets.left + bubbleInsets.right, height: inner.height + bubbleInsets.top + bubbleInsets.bottom)
    }
}

/// A plain stack whose heights are known exactly, so nothing ever jumps while someone scrolls.
final class TranscriptLayout: UICollectionViewLayout {
    static let gap: CGFloat = 18
    var side: CGFloat = 18
    private(set) var tops: [CGFloat] = []
    private(set) var heights: [CGFloat] = []

    func set(_ heights: [CGFloat]) {
        self.heights = heights
        tops = []
        tops.reserveCapacity(heights.count)
        var y: CGFloat = 0
        for height in heights {
            tops.append(y)
            y += height + Self.gap
        }
    }

    /// Nearly always the last row, while an answer comes in.
    func set(_ height: CGFloat, at row: Int) {
        let more = height - heights[row]
        heights[row] = height
        for i in tops.indices.dropFirst(row + 1) { tops[i] += more }
    }

    var height: CGFloat { heights.isEmpty ? 0 : tops[tops.count - 1] + heights[heights.count - 1] }

    override var collectionViewContentSize: CGSize { CGSize(width: collectionView?.bounds.width ?? 0, height: height) }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard heights.indices.contains(indexPath.item) else { return nil }
        let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        attributes.frame = CGRect(x: side, y: tops[indexPath.item], width: max(0, (collectionView?.bounds.width ?? 0) - side * 2), height: heights[indexPath.item])
        return attributes
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        // The first row that ends below the top of the rect.
        var low = 0, high = tops.count
        while low < high {
            let middle = (low + high) / 2
            if tops[middle] + heights[middle] < rect.minY { low = middle + 1 } else { high = middle }
        }
        var found: [UICollectionViewLayoutAttributes] = []
        while low < tops.count, tops[low] <= rect.maxY {
            if let attributes = layoutAttributesForItem(at: IndexPath(item: low, section: 0)) { found.append(attributes) }
            low += 1
        }
        return found
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != collectionView?.bounds.width
    }
}
