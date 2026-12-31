import SwiftUI
import UIKit

/// Lets touches through everywhere except where its views are.
final class PassingView: UIView {
    var takes: (CGPoint) -> Bool = { _ in false }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { takes(point) }
}

/// A bot's place: its header and one conversation.
///
/// The transcript has one owner for where it is scrolled to, this class. While someone is at the end,
/// it follows what comes in. While someone reads further up, nothing moves under their eyes.
final class ChatController: UIViewController {
    let conversation: Conversation
    let headerState = ChatHeaderState()
    private let goHome: () -> Void

    private let layout = TranscriptLayout()
    private lazy var list = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let headerSpace = PassingView()
    private lazy var newer = UIButton(type: .system)

    private var rows: [TranscriptRow] = []
    private var heights: [String: CGFloat] = [:]
    private var measuredWidth: CGFloat = 0
    /// How much of the bottom the message box and the keyboard cover.
    private var covered: CGFloat = 0
    private var follows = true
    private var follower: CADisplayLink?
    private var lastTick: CFTimeInterval = 0

    /// Rows are kept alive this far above the screen, so that none vanishes while the talk moves up.
    private let beyond: CGFloat = 300

    /// Where the words in the message box start, on screen. A sent message leaves from there.
    var messageBox: () -> CGPoint? = { nil }

    init(conversation: Conversation, goHome: @escaping () -> Void) {
        self.conversation = conversation
        self.goHome = goHome
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Look.page
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.4
        view.layer.shadowRadius = 24
        view.layer.shadowOffset = CGSize(width: -10, height: 0)

        list.backgroundColor = .clear
        list.contentInsetAdjustmentBehavior = .never
        list.alwaysBounceVertical = true
        list.keyboardDismissMode = .interactive
        list.delaysContentTouches = false
        list.dataSource = self
        list.delegate = self
        list.accessibilityIdentifier = "transcript"
        list.register(LineCell.self, forCellWithReuseIdentifier: LineCell.name)
        list.register(MineCell.self, forCellWithReuseIdentifier: MineCell.name)
        list.register(AnswerCell.self, forCellWithReuseIdentifier: AnswerCell.name)
        list.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "card")
        view.addSubview(list)

        view.addSubview(headerSpace)

        var look = UIButton.Configuration.filled()
        look.title = "New message"
        look.image = UIImage(systemName: "arrow.down")
        look.imagePadding = 6
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(scale: .small)
        look.baseBackgroundColor = conversation.bot.color.ui
        look.baseForegroundColor = conversation.bot.color.uiWords
        look.cornerStyle = .capsule
        newer.configuration = look
        newer.alpha = 0
        newer.addAction(UIAction { [weak self] _ in self?.goToEnd() }, for: .touchUpInside)
        view.addSubview(newer)

        conversation.changed = { [weak self] in self?.apply($0) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.measuredWidth = 0
            self.view.setNeedsLayout()
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.list.reloadData()
        }
    }

    private var safeTop: CGFloat = -1
    func setSafeTop(_ top: CGFloat) {
        loadViewIfNeeded()
        guard top != safeTop else { return }
        safeTop = top
        children.forEach { $0.view.removeFromSuperview(); $0.removeFromParent() }
        let header = UIHostingController(rootView: ChatHeader(conversation: conversation, state: headerState, safeTop: top, goHome: goHome))
        header.safeAreaRegions = []
        header.view.backgroundColor = .clear
        addChild(header)
        headerSpace.addSubview(header.view)
        header.didMove(toParent: self)
        headerSpace.takes = { $0.y < top + ChatHeader.row }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0 else { return }
        view.layer.shadowPath = UIBezierPath(rect: view.bounds).cgPath
        headerSpace.frame = CGRect(x: 0, y: 0, width: size.width, height: safeTop + ChatHeader.row + ChatHeader.overhang)
        children.first?.view.frame = headerSpace.bounds
        list.bounds.size = CGSize(width: size.width, height: size.height + beyond)
        list.center = CGPoint(x: size.width / 2, y: (size.height - beyond) / 2)
        if measuredWidth != size.width {
            measuredWidth = size.width
            heights = [:]
            rebuild()
            if follows { list.contentOffset.y = end }
        }
        placeNewer()
    }

    private func placeNewer() {
        let size = newer.intrinsicContentSize
        newer.bounds.size = CGSize(width: size.width, height: max(40, size.height))
        newer.center = CGPoint(x: view.bounds.midX, y: view.bounds.height - covered - 26)
    }

    // MARK: Rows

    private var text: TranscriptText { TranscriptText(traits: traitCollection) }
    private var width: CGFloat { max(1, measuredWidth - layout.side * 2) }

    private func rebuild() {
        guard measuredWidth > 0 else { return }
        var before: Date?
        rows = conversation.messages.flatMap { message in
            defer { before = message.at }
            return TranscriptRow.rows(for: message, after: before)
        }
        layout.set(rows.map(height))
        reload()
    }

    private func reload() {
        UIView.performWithoutAnimation {
            layout.invalidateLayout()
            list.reloadData()
            list.layoutIfNeeded()
            setInsets()
        }
    }

    private func height(of row: TranscriptRow) -> CGFloat {
        if case .answer(let answer) = row.kind {
            if answer.state == .thinking { return AnswerCell.thinkingHeight }
            if answer.state == .writing {
                return max(AnswerCell.thinkingHeight, TranscriptText.size(text.words(answer.text, color: Look.ink), width: width).height)
            }
        }
        let key = "\(row.id)-\(row.kindName)"
        if let known = heights[key] { return known }
        let height: CGFloat
        switch row.kind {
        case .time(let time): height = TranscriptText.size(text.small(time), width: width).height
        case .mine(let said, let seconds):
            height = text.bubble(said, width: width).height + (seconds == nil ? 0 : 4 + TranscriptText.size(text.small("Spoken"), width: width).height)
        case .answer(let answer): height = TranscriptText.size(text.words(answer.text, color: Look.ink), width: width).height
        case .table, .gauge, .waiting, .decided:
            let measure = UIHostingController(rootView: RowCard(kind: row.kind, bot: conversation.bot).environment(\.dynamicTypeSize, DynamicTypeSize(traitCollection.preferredContentSizeCategory) ?? .large))
            measure.safeAreaRegions = []
            height = ceil(measure.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        }
        heights[key] = height
        return height
    }

    // MARK: Where it is scrolled to

    private var top: CGFloat { beyond + max(0, safeTop) + ChatHeader.row + ChatHeader.overhang + 16 }
    private var end: CGFloat { max(-list.contentInset.top, layout.height + list.contentInset.bottom - list.bounds.height) }
    private var isAtEnd: Bool { list.contentOffset.y >= end - 40 }

    /// A short talk stands at the bottom, right over the message box.
    private func setInsets() {
        let bottom = covered + 18
        let insets = UIEdgeInsets(top: max(top, list.bounds.height - bottom - layout.height), left: 0, bottom: bottom, right: 0)
        guard insets != list.contentInset else { return }
        let offset = list.contentOffset
        list.contentInset = insets
        list.verticalScrollIndicatorInsets = UIEdgeInsets(top: top - 16, left: 0, bottom: covered, right: 0)
        list.contentOffset = offset
    }

    /// The message box or the keyboard grew or shrank. What is on screen stays right above it.
    func setCovered(_ height: CGFloat) {
        guard abs(height - covered) > 0.5 else { return }
        let more = height - covered, wasAtEnd = follows
        covered = height
        guard isViewLoaded, measuredWidth > 0 else { return }
        setInsets()
        placeNewer()
        // A finger that pulls the keyboard down already moves the talk itself.
        if list.isTracking { return }
        list.contentOffset.y = wasAtEnd ? end : min(end, max(-list.contentInset.top, list.contentOffset.y + more))
    }

    private func goToEnd() {
        follows = true
        showNewer(false)
        keepFollowing()
    }

    private func showNewer(_ shows: Bool) {
        guard (newer.alpha > 0) != shows else { return }
        newer.transform = CGAffineTransform(translationX: 0, y: shows ? 12 : 0)
        Motion.animate(0.22) {
            self.newer.alpha = shows ? 1 : 0
            self.newer.transform = CGAffineTransform(translationX: 0, y: shows ? 0 : 12)
        }
    }

    // MARK: What comes in

    private func apply(_ change: Conversation.Change) {
        guard measuredWidth > 0 else { return }
        switch change {
        case .began(let answer, let mine): begin(answer: answer, mine: mine)
        case .wrote(let id): write(id)
        case .finished(let id): finish(id)
        case .replaced:
            let offset = end - list.contentOffset.y
            rebuild()
            list.contentOffset.y = end - offset
            if !Motion.isCalm { UIView.transition(with: list, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) {} }
        }
    }

    private func begin(answer: Int, mine: Int?) {
        let start = list.contentOffset.y
        let added = conversation.messages.filter { $0.id == answer || $0.id == mine }
        var before = rows.last?.at
        for message in added {
            rows += TranscriptRow.rows(for: message, after: before)
            before = message.at
        }
        layout.set(rows.map(height))
        reload()

        // Someone who sends wants to see it. An answer by itself doesn't take a reader away from what they read.
        guard mine != nil || follows else {
            showNewer(true)
            return
        }
        follows = true
        showNewer(false)
        list.contentOffset.y = end
        list.layoutIfNeeded()
        let answerCell = list.cellForItem(at: IndexPath(item: rows.count - 1, section: 0)) as? AnswerCell
        guard view.window != nil, !view.isHidden, !Motion.isCalm else { return }

        // Everything is in its new place already. It starts from where it was.
        let moved = end - start
        list.transform = CGAffineTransform(translationX: 0, y: moved)
        let bubble = mine.flatMap { mine in rows.lastIndex { $0.message == mine && $0.isMine } }
            .flatMap { list.cellForItem(at: IndexPath(item: $0, section: 0)) as? MineCell }?.bubble
        if let bubble, let from = messageBox() {
            let words = bubble.convert(CGPoint(x: text.bubbleInsets.left, y: bubble.bounds.height - text.bubbleInsets.bottom), to: view)
            bubble.transform = CGAffineTransform(translationX: from.x - words.x, y: from.y - words.y)
            bubble.alpha = 0.4
        }
        Motion.animate(0.36) {
            self.list.transform = .identity
            bubble?.transform = .identity
            bubble?.alpha = 1
        }
        answerCell?.enter()
    }

    private func row(of answer: Int) -> Int? {
        rows.lastIndex { row in
            if case .answer = row.kind { return row.message == answer }
            return false
        }
    }

    private func current(_ id: Int) -> Answer? {
        guard case .answer(let answer) = conversation.messages.last(where: { $0.id == id })?.kind else { return nil }
        return answer
    }

    private func write(_ id: Int) {
        guard let at = row(of: id), let answer = current(id) else { return }
        rows[at].kind = .answer(answer)
        resize(at)
        (list.cellForItem(at: IndexPath(item: at, section: 0)) as? AnswerCell)?.write(answer, bot: conversation.bot, text: text)
        if follows { keepFollowing() } else { showNewer(true) }
    }

    private func finish(_ id: Int) {
        guard let at = row(of: id), let answer = current(id) else { return }
        rows[at].kind = .answer(answer)
        resize(at)
        (list.cellForItem(at: IndexPath(item: at, section: 0)) as? AnswerCell)?.write(answer, bot: conversation.bot, text: text)
        keepFollowing()
        if conversation.isOpen {
            UIAccessibility.post(notification: .announcement, argument: "\(conversation.bot.name): \(answer.text)")
        }
    }

    private func resize(_ at: Int) {
        let height = self.height(of: rows[at])
        guard abs(height - layout.heights[at]) > 0.5 else { return }
        layout.set(height, at: at)
        UIView.performWithoutAnimation {
            let offset = list.contentOffset
            layout.invalidateLayout()
            list.layoutIfNeeded()
            setInsets()
            list.contentOffset = offset
        }
    }

    /// Glides to the end, a part of the way with each picture, so a new line never makes the talk jump.
    private func keepFollowing() {
        guard follower == nil, view.window != nil, !view.isHidden else {
            if follower == nil, follows { list.contentOffset.y = end }
            return
        }
        lastTick = CACurrentMediaTime()
        let link = CADisplayLink(target: Ticker { [weak self] in self?.tick() ?? false }, selector: #selector(Ticker.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        follower = link
    }

    /// Returns whether there is more to do.
    private func tick() -> Bool {
        let now = CACurrentMediaTime(), passed = min(0.05, now - lastTick)
        lastTick = now
        var more = false
        for case let cell as AnswerCell in list.visibleCells where cell.fade(at: now) { more = true }
        if follows, !list.isTracking {
            let left = end - list.contentOffset.y
            if abs(left) < 0.5 || Motion.isCalm {
                if left != 0 { list.contentOffset.y = end }
            } else {
                list.contentOffset.y += left * (1 - exp(-passed * 12))
                more = true
            }
        }
        if !more { follower = nil }
        return more
    }

    /// Shown again, after it was away.
    func willShow(enters: Bool) {
        if follows { list.contentOffset.y = end }
        guard enters, !Motion.isCalm else { return }
        headerState.arrived = false
        DispatchQueue.main.async {
            withAnimation(Motion.bounce.delay(0.13)) { self.headerState.arrived = true }
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        goHome()
        return true
    }
}

/// A display link keeps its target alive. This one lets go of itself.
@MainActor private final class Ticker: NSObject {
    private let work: () -> Bool
    init(_ work: @escaping () -> Bool) { self.work = work }
    @objc func tick(_ link: CADisplayLink) { if !work() { link.invalidate() } }
}

private extension TranscriptRow {
    var isMine: Bool { if case .mine = kind { true } else { false } }
    var kindName: String {
        switch kind {
        case .time: "time"
        case .mine: "mine"
        case .answer(let answer): "answer\(answer.text.count)"
        case .table: "table"
        case .gauge: "gauge"
        case .waiting: "waiting"
        case .decided: "decided"
        }
    }
}

extension ChatController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let row = rows[indexPath.item], bot = conversation.bot
        func cell<Cell: UICollectionViewCell>(_ name: String, _ kind: Cell.Type) -> Cell {
            guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: name, for: indexPath) as? Cell else { fatalError("\(name) is registered as \(kind)") }
            return cell
        }
        switch row.kind {
        case .time(let time):
            let line = cell(LineCell.name, LineCell.self)
            line.show(text.small(time))
            return line
        case .mine(let said, let seconds):
            let mine = cell(MineCell.name, MineCell.self)
            mine.show(said, spokenSeconds: seconds, bot: bot, text: text, width: width)
            return mine
        case .answer(let answer):
            let words = cell(AnswerCell.name, AnswerCell.self)
            words.show(answer, bot: bot, text: text)
            return words
        case .table, .gauge, .waiting, .decided:
            let card = cell("card", UICollectionViewCell.self)
            card.contentConfiguration = UIHostingConfiguration {
                RowCard(kind: row.kind, bot: bot) { [weak self] in self?.conversation.decide($0, $1, allows: $2) }
            }.margins(.all, 0)
            return card
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // The face makes room as soon as someone reads back.
        let back = end - list.contentOffset.y > 60 && layout.height > list.bounds.height - beyond
        if headerState.tucked != back { headerState.tucked = back }
        if list.isTracking || list.isDecelerating {
            follows = isAtEnd
            if follows { showNewer(false) }
        }
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        follows = false
        return true
    }

    /// Every message has its exact time, and what can be done with it, when it is held.
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let at = indexPaths.first?.item else { return nil }
        let row = rows[at], words: String
        switch row.kind {
        case .mine(let said, _): words = said
        case .answer(let answer) where answer.state == .done: words = answer.text
        default: return nil
        }
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(title: TranscriptRow.time(row.at), children: [
                UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = words },
            ])
        })
    }

    private func preview(at indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = list.cellForItem(at: indexPath) else { return nil }
        let look = UIPreviewParameters()
        look.backgroundColor = .clear
        if let mine = cell as? MineCell {
            look.visiblePath = UIBezierPath(roundedRect: mine.bubble.bounds, cornerRadius: 20)
            return UITargetedPreview(view: mine.bubble, parameters: look)
        }
        return UITargetedPreview(view: cell.contentView, parameters: look)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        preview(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, dismissalPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        preview(at: indexPath)
    }
}
