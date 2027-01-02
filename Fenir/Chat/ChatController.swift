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
    private lazy var toTop = jump("arrow.up", "Go to the first message", "to-top") { [weak self] in self?.goToTop() }
    private lazy var toEnd = jump("arrow.down", "Go to the last message", "to-end") { [weak self] in self?.goToEnd() }

    private var rows: [TranscriptRow] = []
    private var heights: [String: CGFloat] = [:]
    private var measuredWidth: CGFloat = 0
    /// How much of the bottom the message box and the keyboard cover.
    private var covered: CGFloat = 0
    private var follows = true
    /// The way down was tapped, and the list is still on its way.
    private var goesToEnd = false
    private var ticker: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var glide = Glide()
    private var flight: Flight?
    /// The answer that still holds the place its face had. It goes with the next message.
    private var roomy: String?
    /// Where a face was that has just been interrupted.
    private var leftFace: (place: CGPoint, at: CFTimeInterval)?
    /// Something came in while nobody looked. It is simply there when the chat opens.
    private var isStale = false

    /// Rows are kept alive this far above the screen, so that none vanishes while the talk moves up.
    private let beyond: CGFloat = 300

    /// The header was tapped: the bot's own page.
    var openBot: () -> Void = {}

    var openTask: (String) -> Void = { _ in }
    var openComingUp: () -> Void = {}
    /// Those of an answer, at one of them or at all.
    var openCommands: (String, String?) -> Void = { _, _ in }

    /// Puts words back into the message box.
    var edit: (String) -> Void = { _ in }
    var giveBack: (String) -> Void = { _ in }

    /// Where the words in the message box start, on screen. A sent message leaves from there.
    var messageBox: (_ spoken: Bool) -> CGPoint? = { _ in nil }

    private let look: @MainActor (Attached) async -> Void
    private var fileActs: FileActs { FileActs(picture: { [weak conversation] in await conversation?.picture($0) }, open: look) }

    init(conversation: Conversation, look: @escaping @MainActor (Attached) async -> Void = { _ in }, goHome: @escaping () -> Void) {
        self.conversation = conversation
        self.look = look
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
        look.title = String(localized: "New message")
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
        view.addSubview(toTop)
        view.addSubview(toEnd)

        conversation.changed = { [weak self] in self?.apply($0) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.measuredWidth = 0
            self.view.setNeedsLayout()
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.list.reloadData()
        }
    }

    /// A small round button for one end of the talk. It is there only while that end is far away.
    private func jump(_ sign: String, _ label: LocalizedStringResource, _ name: String, go: @escaping () -> Void) -> UIButton {
        var look = UIButton.Configuration.filled()
        look.image = UIImage(systemName: sign)
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        look.baseBackgroundColor = Look.raisedMore
        look.baseForegroundColor = Look.ink
        look.cornerStyle = .capsule
        let button = UIButton(configuration: look, primaryAction: UIAction { _ in go() })
        button.bounds.size = CGSize(width: 44, height: 44)
        button.alpha = 0
        button.accessibilityLabel = String(localized: label)
        button.accessibilityIdentifier = name
        button.layer.shadowOpacity = 0.25
        button.layer.shadowRadius = 8
        button.layer.shadowOffset = CGSize(width: 0, height: 3)
        return button
    }

    private var safeTop: CGFloat = -1
    func setSafeTop(_ top: CGFloat) {
        loadViewIfNeeded()
        guard top != safeTop else { return }
        safeTop = top
        children.forEach { $0.view.removeFromSuperview(); $0.removeFromParent() }
        let header = UIHostingController(rootView: ChatHeader(conversation: conversation, state: headerState, safeTop: top, goHome: goHome) { [weak self] in self?.openBot() })
        header.safeAreaRegions = []
        header.view.backgroundColor = .clear
        addChild(header)
        headerSpace.addSubview(header.view)
        header.didMove(toParent: self)
        headerSpace.takes = { [headerState, unowned headerSpace] in $0.y < top + ChatHeader.row || !headerState.tucked && ChatHeader.face(top).contains(headerSpace.way > 0 ? $0 : CGPoint(x: headerSpace.bounds.width - $0.x, y: $0.y)) }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0 else { return }
        view.layer.shadowPath = UIBezierPath(rect: view.bounds).cgPath
        view.layer.shadowOffset.width = -10 * view.way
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
        let x = view.way > 0 ? view.bounds.width - 14 - 22 : 14 + 22, y = view.bounds.height - covered - 14 - 22
        toEnd.center = CGPoint(x: x, y: y)
        toTop.center = CGPoint(x: x, y: y - 44 - 8)
    }

    /// While someone reads back, both ends are one tap away.
    private func showJumps() {
        let below = end - list.contentOffset.y, above = list.contentOffset.y + list.contentInset.top
        let far = view.bounds.height / 2
        // Not beside "New message", which goes there too, and not while it is already on its way.
        show(toEnd, below > far && !goesToEnd && newer.alpha == 0)
        show(toTop, below > far && above > far)
    }

    private func show(_ button: UIButton, _ shows: Bool) {
        guard (button.alpha > 0) != shows else { return }
        if shows { button.transform = CGAffineTransform(scaleX: 0.7, y: 0.7) }
        Motion.animate(0.22) {
            button.alpha = shows ? 1 : 0
            button.transform = shows ? .identity : CGAffineTransform(scaleX: 0.7, y: 0.7)
        }
    }

    // MARK: Rows

    private var text: TranscriptText { TranscriptText(traits: traitCollection) }
    private var width: CGFloat { max(1, measuredWidth - layout.side * 2) }

    private func rebuild() {
        guard measuredWidth > 0 else { return }
        var before: Date?
        rows = conversation.messages.flatMap { message in
            defer { before = message.at }
            return TranscriptRow.rows(for: message, after: before, opened: opened)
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
        showJumps()
    }

    private func height(of row: TranscriptRow) -> CGFloat {
        if case .answer(let answer) = row.kind {
            let above = AnswerCell.above(answer.workInShort.map(text.small))
            if answer.state != .done || row.message == roomy {
                return AnswerCell.height(words: answer.text.isEmpty ? 0 : above + AnswerBody.of(answer.text, in: text, width: width).height)
            }
        }
        var key = "\(row.id)-\(row.kindName)"
        if case .turn = row.kind { key += "-" + conversation.bot.name } // its words have the name
        if let known = heights[key] { return known }
        let height: CGFloat
        switch row.kind {
        case .time(let time): height = TranscriptText.size(text.small(time), width: width).height
        case .mine(let mine):
            height = text.bubble(mine.shown, width: width).height + (mine.below.map { 4 + TranscriptText.size(text.small($0), width: width).height } ?? 0)
        case .answer(let answer): height = AnswerCell.above(answer.workInShort.map(text.small)) + AnswerBody.of(answer.text, in: text, width: width).height
        case .table, .gauge, .waiting, .decided, .ended, .files, .note, .tasks, .commands, .planning, .reminder, .refused, .turn:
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
    private var isAtEnd: Bool { list.contentOffset.y >= end - 60 }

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
        goesToEnd = true
        showNewer(false)
        jump(to: end)
        // Without an animation, or with no way to go, nobody says that it has arrived.
        if Motion.isCalm || abs(end - list.contentOffset.y) < 1 { goesToEnd = false }
    }

    private func goToTop() {
        goesToEnd = false
        follows = false
        jump(to: -list.contentInset.top)
    }

    /// However long the talk is, only its last bit of way is seen, so it takes no longer from far away.
    private func jump(to goal: CGFloat) {
        stopGliding()
        let left = goal - list.contentOffset.y, seen = view.bounds.height * 1.2
        if abs(left) > seen { list.contentOffset.y = goal - (left > 0 ? seen : -seen) }
        list.setContentOffset(CGPoint(x: 0, y: goal), animated: !Motion.isCalm)
    }

    /// The talk is at its end at once, and glides there from where it was on screen.
    private func glideToEnd(from offset: CGFloat) {
        let end = self.end
        goesToEnd = false
        list.contentOffset.y = end
        guard isSeen, !Motion.isCalm else {
            stopGliding()
            return
        }
        // Only what is near can be seen moving.
        glide.add(max(-beyond, min(view.bounds.height, end - offset)))
        list.transform = CGAffineTransform(translationX: 0, y: glide.left)
        startTicking()
    }

    private func stopGliding() {
        glide.stop()
        list.transform = .identity
    }

    private var isSeen: Bool { view.window != nil && !view.isHidden }

    private func showNewer(_ shows: Bool) {
        guard (newer.alpha > 0) != shows else { return }
        newer.transform = CGAffineTransform(translationX: 0, y: shows ? 12 : 0)
        Motion.animate(0.22) {
            self.newer.alpha = shows ? 1 : 0
            self.newer.transform = CGAffineTransform(translationX: 0, y: shows ? 0 : 12)
        }
        showJumps()
    }

    // MARK: What comes in

    private func apply(_ change: Conversation.Change) {
        guard measuredWidth > 0 else { return }
        guard isSeen else {
            isStale = true
            return
        }
        switch change {
        case .came(let messages, let mine): come(messages, mine: mine)
        case .worked(let id): work(id)
        case .wrote(let id): write(id)
        case .finished(let id): finish(id)
        case .ended(let id): announce(id)
        case .tasks(let id): showTasks(of: id)
        case .commands(let id): showCommands(of: id)
        case .older:
            // What someone reads stays where it is, also while it still rolls.
            let offset = end - list.contentOffset.y
            rebuild()
            list.bounds.origin.y = end - offset
        case .replaced:
            newer.configuration?.baseBackgroundColor = conversation.bot.color.ui
            newer.configuration?.baseForegroundColor = conversation.bot.color.uiWords
            // What stands at the top stays there, if it is still there. Something new can be above it or below it.
            let offset = end - list.contentOffset.y, line = list.contentOffset.y + list.contentInset.top
            let read = follows ? nil : layout.tops.indices.first { layout.tops[$0] + layout.heights[$0] > line }.map { (id: rows[$0].id, from: layout.tops[$0] - list.contentOffset.y) }
            rebuild()
            list.contentOffset.y = end - offset
            if let read, let at = rows.firstIndex(where: { $0.id == read.id }) { list.contentOffset.y = max(-list.contentInset.top, min(end, layout.tops[at] - read.from)) }
            if !Motion.isCalm { UIView.transition(with: list, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) {} }
        }
    }

    /// More rows, without drawing the others again: one of them can still be on its way.
    private func insert(_ new: [TranscriptRow], at place: Int) {
        let isKnown = list.numberOfItems(inSection: 0) == rows.count
        rows.insert(contentsOf: new, at: place)
        layout.set(rows.map(height))
        guard isKnown, !new.isEmpty else { return reload() }
        UIView.performWithoutAnimation {
            let offset = list.contentOffset
            layout.invalidateLayout()
            list.insertItems(at: new.indices.map { IndexPath(item: place + $0, section: 0) })
            list.layoutIfNeeded()
            setInsets()
            list.contentOffset = offset
        }
        showJumps()
    }

    private func come(_ messages: [String], mine: String?) {
        let start = list.contentOffset.y
        roomy = nil
        var before = rows.last?.at, added: [TranscriptRow] = []
        for message in conversation.messages.suffix(messages.count) {
            added += TranscriptRow.rows(for: message, after: before, opened: opened)
            before = message.at
        }
        insert(added, at: rows.count)

        // Someone who sends wants to see it. An answer by itself doesn't take a reader away from what they read.
        guard mine != nil || follows else {
            showNewer(true)
            return
        }
        follows = true
        showNewer(false)
        glideToEnd(from: start)
        list.layoutIfNeeded()
        guard isSeen, !Motion.isCalm else { return }

        let now = CACurrentMediaTime()
        if let mine, let at = rows.lastIndex(where: { $0.message == mine && $0.isMine }), let cell = cell(at) as? MineCell, let start = messageBox(rows[at].isSpoken) {
            if let flight, let row = rows.lastIndex(where: { $0.message == flight.message && $0.isMine }) { (self.cell(row) as? MineCell)?.land() }
            flight = Flight(message: mine, start: start, began: now)
            cell.leave()
            fly(at: now)
        }
        for (at, row) in rows.enumerated().suffix(3) {
            guard case .time = row.kind, row.message == mine, let line = cell(at) else { continue }
            line.contentView.alpha = 0
            UIView.animate(withDuration: 0.26, delay: 0.18) { line.contentView.alpha = 1 }
        }
        let place = leftFace.flatMap { now - $0.at < 0.1 ? $0.place : nil }
        leftFace = nil
        (cell(rows.count - 1) as? AnswerCell)?.enter(from: place)
    }

    private func cell(_ row: Int) -> UICollectionViewCell? { list.cellForItem(at: IndexPath(item: row, section: 0)) }

    /// Returns whether the message is still on its way.
    @discardableResult private func fly(at now: CFTimeInterval) -> Bool {
        guard let flight else { return false }
        guard let row = rows.lastIndex(where: { $0.message == flight.message && $0.isMine }), let cell = cell(row) as? MineCell, flight.share(at: now) < 1 else {
            if let row = rows.lastIndex(where: { $0.message == flight.message && $0.isMine }) { (self.cell(row) as? MineCell)?.land() }
            self.flight = nil
            headerState.landed += 1
            return false
        }
        // Where the last line of its words begins, wherever the page is now.
        let bubble = cell.bubble, inset = text.bubbleInsets
        let goal = cell.contentView.convert(CGPoint(x: bubble.center.x - (bubble.bounds.width / 2 - inset.left) * cell.way, y: bubble.center.y + bubble.bounds.height / 2 - inset.bottom), to: view)
        let left = flight.left(to: goal, at: now)
        bubble.transform = CGAffineTransform(translationX: left.x, y: left.y)
        return true
    }

    private func row(of answer: String) -> Int? {
        rows.lastIndex { row in
            if case .answer = row.kind { return row.message == answer }
            return false
        }
    }

    private func current(_ id: String) -> Answer? {
        guard case .answer(let answer) = conversation.messages.last(where: { $0.id == id })?.kind else { return nil }
        return answer
    }

    private func work(_ id: String) {
        guard let at = row(of: id), let answer = current(id) else { return }
        if answer.state != .thinking { return write(id) }
        rows[at].kind = .answer(answer)
        (cell(at) as? AnswerCell)?.work(on: answer)
    }

    private func write(_ id: String) {
        guard let at = row(of: id), let answer = current(id) else { return }
        let start = list.contentOffset.y
        rows[at].kind = .answer(answer)
        resize(at)
        (cell(at) as? AnswerCell)?.write(answer, text: text, width: width)
        if follows { glideToEnd(from: start) } else { showNewer(true) }
        startTicking()
    }

    private func finish(_ id: String) {
        if isSeen { roomy = id }
        if let at = row(of: id), let cell = cell(at) as? AnswerCell, let place = cell.facePlace { leftFace = (place, CACurrentMediaTime()) }
        write(id)
        showCommands(of: id)
        if let at = row(of: id), let message = conversation.messages.last(where: { $0.id == id }) {
            let start = list.contentOffset.y, more = TranscriptRow.rows(for: message, after: message.at).drop { if case .answer = $0.kind { false } else { true } }.dropFirst().filter { !$0.isCommands }
            if !more.isEmpty {
                insert(more, at: rows.indices.contains(at + 1) && rows[at + 1].isCommands ? at + 2 : at + 1)
                if follows { glideToEnd(from: start) }
            }
        }
        announce(id)
    }
    private func announce(_ id: String) {
        if conversation.isOpen, let answer = current(id) {
            UIAccessibility.post(notification: .announcement, argument: "\(conversation.bot.name): \(Written.plain(answer.text))")
        }
    }

    // MARK: Tasks that an answer started

    /// The answers whose many tasks the person wants to see one by one.
    private var opened: Set<String> = []

    /// How they are changes while someone reads, also far above. What is being read stays where it is.
    private func showTasks(of id: String) {
        guard let tasks = current(id)?.tasks, !tasks.isEmpty, let answer = row(of: id) else { return }
        let start = list.contentOffset.y, before = layout.height, kind = TranscriptRow.Kind.tasks(tasks, isOpen: opened.contains(id))
        let isAbove: Bool
        if let at = rows.firstIndex(where: { $0.message == id && $0.isTasks }) {
            isAbove = layout.tops[at] + layout.heights[at] < start + list.contentInset.top
            rows[at].kind = kind
            resize(at)
            redraw(at)
        } else {
            isAbove = layout.tops[answer] < start + list.contentInset.top
            insert([TranscriptRow(id: "\(id)-\(TranscriptRow.tasks)", message: id, at: rows[answer].at, kind: kind)], at: answer)
        }
        if follows { glideToEnd(from: start) } else if isAbove { list.contentOffset.y = start + layout.height - before }
    }

    /// The commands under an answer: they come, change and go while it is read, and some go on after it.
    private func showCommands(of id: String) {
        guard let it = current(id), let answer = row(of: id) else { return }
        (cell(answer) as? AnswerCell)?.lead(it)
        let start = list.contentOffset.y, before = layout.height, kind = RanBelow(it).map(TranscriptRow.Kind.commands), there = rows.firstIndex { $0.message == id && $0.isCommands }
        let isAbove = layout.tops[there ?? answer] + layout.heights[there ?? answer] < start + list.contentInset.top
        switch (there, kind) {
        case (let at?, let kind?):
            rows[at].kind = kind
            resize(at)
            redraw(at)
        case (let at?, nil): remove(at)
        case (nil, let kind?): insert([TranscriptRow(id: "\(id)-\(TranscriptRow.commands)", message: id, at: rows[answer].at, kind: kind)], at: answer + 1)
        case (nil, nil): return
        }
        if follows { glideToEnd(from: start) } else if isAbove { list.contentOffset.y = start + layout.height - before }
    }

    private func remove(_ at: Int) {
        let isKnown = list.numberOfItems(inSection: 0) == rows.count
        rows.remove(at: at)
        layout.set(rows.map(height))
        guard isKnown else { return reload() }
        UIView.performWithoutAnimation {
            let offset = list.contentOffset
            layout.invalidateLayout()
            list.deleteItems(at: [IndexPath(item: at, section: 0)])
            list.layoutIfNeeded()
            setInsets()
            list.contentOffset = offset
        }
        showJumps()
    }

    func unfold(_ id: String) {
        guard let at = rows.firstIndex(where: { $0.message == id && $0.isTasks }), case .tasks(let lines, let isOpen) = rows[at].kind else { return }
        if isOpen { opened.remove(id) } else { opened.insert(id) }
        rows[at].kind = .tasks(lines, isOpen: !isOpen)
        layout.set(height(of: rows[at]), at: at)
        stopGliding()
        redraw(at)
        // What is below makes room, and the line that was pressed stays under the finger.
        Motion.animate(0.3) {
            let offset = self.list.contentOffset
            self.layout.invalidateLayout()
            self.list.layoutIfNeeded()
            self.setInsets()
            self.list.contentOffset.y = max(-self.list.contentInset.top, min(offset.y, self.end))
        }
        follows = isAtEnd
        showJumps()
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    private func redraw(_ at: Int) {
        guard list.numberOfItems(inSection: 0) == rows.count else { return reload() }
        UIView.performWithoutAnimation { list.reconfigureItems(at: [IndexPath(item: at, section: 0)]) }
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
        showJumps()
    }

    /// The one clock for everything here that moves with each picture.
    private func startTicking() {
        guard ticker == nil, isSeen else { return }
        lastTick = CACurrentMediaTime()
        let link = CADisplayLink(target: Ticker { [weak self] in self?.tick() ?? false }, selector: #selector(Ticker.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        ticker = link
    }

    /// Returns whether there is more to do.
    private func tick() -> Bool {
        let now = CACurrentMediaTime(), passed = min(0.05, now - lastTick)
        lastTick = now
        var more = glide.go(for: passed)
        list.transform = CGAffineTransform(translationX: 0, y: glide.left)
        if fly(at: now) { more = true }
        for case let cell as AnswerCell in list.visibleCells where cell.tick(at: now, passed: passed) { more = true }
        if !more { ticker = nil }
        return more
    }

    private func act(_ action: RowAction, on message: String) {
        switch action {
        case .decide(let decision): conversation.decide(message, decision)
        case .askAgain: conversation.askAgain(message)
        case .tryAgain: conversation.tryAgain(message)
        case .open(let task): openTask(task)
        case .plan(let act): conversation.plan(message, act)
        case .comingUp: openComingUp()
        case .unfold: unfold(message)
        case .commands(let command): openCommands(message, command)
        case .stopCommand(let command): conversation.stop(command: command, of: message)
        case .turn(let act): Task { [conversation, giveBack] in if let words = await conversation.turn(message, act) { giveBack(words) } } // also once this page is gone
        case .edit: if let words = conversation.takeBack(message) { edit(words) }
        }
    }

    /// Shown again, after it was away.
    func willShow(enters: Bool) {
        if isStale {
            isStale = false
            roomy = nil
            rebuild()
        }
        stopGliding()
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
    var isTasks: Bool { if case .tasks = kind { true } else { false } }
    var isCommands: Bool { if case .commands = kind { true } else { false } }
    var isMine: Bool { if case .mine = kind { true } else { false } }
    var isSpoken: Bool { if case .mine(let mine) = kind { mine.isSpoken } else { false } }
    var kindName: String {
        switch kind {
        case .time: "time"
        case .mine(let mine): "mine\(mine.shown)\(mine.below ?? "")"
        case .answer(let answer): "answer\(answer.text.count)"
        case .table: "table"
        case .gauge: "gauge"
        case .waiting(let message):
            if case .approval(let approval) = message.kind { "waiting\(approval.problem ?? "")" } else { "waiting" }
        case .decided: "decided"
        case .ended(let end): "ended\(end)"
        case .files(let files, _, let below): "files\(files)\(below ?? "")"
        case .note: "note"
        case .tasks(let lines, let isOpen): "tasks\(lines)\(isOpen)"
        // What one printed changes nothing here.
        case .commands(let below): "commands\(below.more)\(below.shown.map { "\($0.id)\($0.text == nil)\($0.words)\($0.isStopping)\($0.isAsked)\($0.problem ?? "")" })"
        case .planning(let planning): "planning\(planning)"
        case .reminder(let reminder): "reminder\(reminder)"
        case .refused(let why): "refused\(why)"
        case .turn(let turn): "turn\(turn)"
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
        case .mine(let said):
            let mine = cell(MineCell.name, MineCell.self)
            mine.show(said, bot: bot, text: text, width: width)
            return mine
        case .answer(let answer):
            let words = cell(AnswerCell.name, AnswerCell.self)
            words.show(answer, bot: bot, text: text, width: width)
            words.openCommands = { [weak self] in self?.openCommands(row.message, nil) }
            return words
        case .table, .gauge, .waiting, .decided, .ended, .files, .note, .tasks, .commands, .planning, .reminder, .refused, .turn:
            let card = cell("card", UICollectionViewCell.self)
            card.contentConfiguration = UIHostingConfiguration {
                RowCard(kind: row.kind, bot: bot, acts: fileActs) { [weak self] in self?.act($0, on: row.message) }
                    .id(row.id) // the cell may have been another row's, with another picture
            }.margins(.all, 0)
            return card
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // The face makes room as soon as someone reads back.
        let back = end - list.contentOffset.y > 60 && layout.height > list.bounds.height - beyond
        if headerState.tucked != back { headerState.tucked = back }
        // Older ones are there before someone gets to them.
        if conversation.hasOlder, isSeen, list.contentOffset.y + list.contentInset.top < view.bounds.height * 1.5 { conversation.loadOlder() }
        showJumps()
        if list.isTracking || list.isDecelerating {
            follows = isAtEnd
            if follows { showNewer(false) }
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        goesToEnd = false
        showJumps()
    }

    /// A finger takes the talk where it is on screen, also in the middle of a glide.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        goesToEnd = false
        guard glide.left != 0 else { return }
        list.contentOffset.y -= glide.left
        stopGliding()
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        goesToEnd = false
        follows = false
        return true
    }

    /// Every message has its exact time, and what can be done with it, when it is held.
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let at = indexPaths.first?.item else { return nil }
        let row = rows[at], words: String
        var waits = false
        switch row.kind {
        case .mine(let mine):
            words = mine.text
            if case .waits = mine.voice {
                switch mine.state {
                case .sent, .queued: waits = true
                default: break
                }
            }
        case .answer(let answer) where answer.state == .done: words = answer.text
        default: return nil
        }
        var actions: [UIAction] = []
        if !words.isEmpty { actions.append(UIAction(title: String(localized: .copy), image: UIImage(systemName: "doc.on.doc")) { _ in Copied.put(words) }) }
        if waits {
            actions.append(UIAction(title: String(localized: "Go on without the words"), image: UIImage(systemName: "forward.end")) { [weak self] _ in self?.conversation.goOnWithoutWords(row.message) })
        }
        return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(title: TranscriptRow.time(row.at), children: actions) })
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
