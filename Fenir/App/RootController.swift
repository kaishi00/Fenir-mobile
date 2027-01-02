import SwiftUI
import UIKit

/// Holds the pages, and the one thing at the bottom that all of them share.
///
/// Home lies at the back. A chat comes in over it from the right and goes back the same way, also under a finger.
/// Pages are moved by the system's own animations, so they stay smooth whatever else the app is doing.
final class RootController: UIViewController {
    private let model: AppModel
    private let pages = UIView()
    private let home: UIHostingController<HomeView>
    private var chats: [String: ChatController] = [:]
    private let dockSpace = PassingView()
    private let dock: UIHostingController<DockLayer>
    private var dockBottom: NSLayoutConstraint?
    private var settings: UIHostingController<SettingsView>?
    /// A page behind one of their rows is open. Its own swipe leads back from there.
    private var settingsAreDeep = false
    private let touches = TouchWatcher()
    private var interruptions: Interruptions?
    private let lightTick = UIImpactFeedbackGenerator(style: .light)
    private let strongTick = UIImpactFeedbackGenerator(style: .medium)

    private var movement: UIViewPropertyAnimator?
    private var whenMoved: (() -> Void)?
    private var pull: Pull?

    /// A swipe under way, and the pages it moves.
    private enum Pull {
        case back(top: UIView, under: UIView, from: CGFloat)
        case side(CGFloat)
    }

    private let backPan = UIPanGestureRecognizer()
    private let sidePan = UIPanGestureRecognizer()
    /// Where the finger of a swipe came down.
    private var cameDown = CGPoint.zero

    init(model: AppModel) {
        self.model = model
        home = UIHostingController(rootView: HomeView(model: model))
        dock = UIHostingController(rootView: DockLayer(model: model))
        super.init(nibName: nil, bundle: nil)
        model.stage = self
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Look.page
        view.addSubview(pages)
        add(home, to: pages)

        dockSpace.takes = { [weak self] in self?.dockTakes($0) ?? false }
        dockSpace.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dockSpace)
        add(dock, to: dockSpace)
        dock.view.backgroundColor = .clear
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let bottom = dockSpace.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        dockBottom = bottom
        NSLayoutConstraint.activate([
            bottom,
            dockSpace.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dockSpace.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dockSpace.heightAnchor.constraint(equalToConstant: 620),
        ])

        backPan.addTarget(self, action: #selector(pulledBack))
        sidePan.addTarget(self, action: #selector(pulledAside))
        for pan in [backPan, sidePan] {
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
        }
        view.addGestureRecognizer(backPan)
        dockSpace.addGestureRecognizer(sidePan)
        touches.second = { [weak self] in
            if self?.model.dictation?.phase == .held { self?.model.interrupted() }
        }
        touches.counted = { [weak model] in model?.fingers = $0 }
        touches.delegate = self
        view.addGestureRecognizer(touches)
        interruptions = Interruptions { [weak model] in model?.interrupted() }

        for (name, shows) in [(UIResponder.keyboardWillShowNotification, true), (UIResponder.keyboardWillHideNotification, false)] {
            NotificationCenter.default.addObserver(self, selector: shows ? #selector(keyboardComes) : #selector(keyboardGoes), name: name, object: nil)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Each chat is ready before it is first opened, one at a time so that nothing waits for it.
        for (at, conversation) in model.conversations.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 + Double(at) * 0.12) { [weak self] in
                guard let self else { return }
                let chat = self.chat(conversation)
                if self.model.current != conversation.id, self.movement == nil { chat.view.layoutIfNeeded() }
            }
        }
    }

    private func add(_ child: UIViewController, to space: UIView) {
        (child as? any FreeOfSafeArea)?.leaveSafeAreaToModel()
        addChild(child)
        space.addSubview(child.view)
        child.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if model.width != size.width { model.width = size.width }
        if model.safeTop != view.safeAreaInsets.top { model.safeTop = view.safeAreaInsets.top }
        place(pages, in: view.bounds)
        place(home.view, in: view.bounds)
        chats.values.forEach { place($0.view, in: view.bounds); $0.setSafeTop(view.safeAreaInsets.top) }
        if let settings { place(settings.view, in: view.bounds) }
        dock.view.frame = dockSpace.bounds
        if !keyboardIsUp { dockBottom?.constant = -max(12, view.safeAreaInsets.bottom - 8) }
        if let current = model.current { chats[current]?.setCovered(covered) }
    }

    /// Pages are moved with their transform, so their place is set without touching it.
    private func place(_ page: UIView, in bounds: CGRect) {
        page.bounds.size = bounds.size
        page.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    private var covered: CGFloat { view.bounds.height - dockSpace.frame.maxY + chatDockHeight }
    /// The message box, also while the bar at the bottom still is something else.
    private var chatDockHeight: CGFloat { model.current == nil ? model.composerHeight : model.dockHeight }

    private func dockTakes(_ point: CGPoint) -> Bool {
        let height = model.dictation == nil ? model.dockHeight : max(model.dockHeight, model.panelHeight)
        return point.y > dockSpace.bounds.height - height
    }

    // MARK: Keyboard

    private var keyboardIsUp = false
    @objc private func keyboardComes(_ note: Notification) { keyboard(note, up: true) }
    @objc private func keyboardGoes(_ note: Notification) { keyboard(note, up: false) }

    private func keyboard(_ note: Notification, up: Bool) {
        keyboardIsUp = up
        dockBottom?.constant = up ? -8 : -max(12, view.safeAreaInsets.bottom - 8)
        let time = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval ?? 0.25
        let curve = note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 7
        UIView.animate(withDuration: time, delay: 0, options: [UIView.AnimationOptions(rawValue: curve << 16), .allowUserInteraction]) {
            self.view.layoutIfNeeded()
        }
    }

    // MARK: Pages

    private var width: CGFloat { view.bounds.width }

    private func chat(_ conversation: Conversation) -> ChatController {
        if let chat = chats[conversation.id] { return chat }
        let chat = ChatController(conversation: conversation, look: { [weak self, weak conversation] file in if let conversation { await self?.model.look(at: file, of: conversation) } }) { [weak self] in self?.goBack() }
        chat.edit = { [weak self] in self?.model.edit($0, in: conversation.id) }
        chat.giveBack = { [weak self] in self?.model.giveBack($0, in: conversation.id) }
        chat.openTask = { [weak self] in self?.model.openBeside($0) }
        chat.openCommands = { [weak self] in self?.openCommands(of: $0, at: $1, in: conversation) }
        chat.openComingUp = { [weak self] in self?.openPlan(at: .comingUp) }
        chat.openBot = { [weak self] in self?.openPage(of: conversation) }
        chats[conversation.id] = chat
        chat.view.isHidden = true
        add(chat, to: pages)
        place(chat.view, in: view.bounds)
        chat.setSafeTop(view.safeAreaInsets.top)
        chat.setCovered(covered)
        chat.messageBox = { [weak self] spoken in
            guard let self else { return nil }
            // Where the last line in the message box starts, at its lower edge. What was said starts at the box's own edge.
            let x: CGFloat = spoken ? 12 + 20 : 12 + 6 + 46 + 6
            return CGPoint(x: self.view.way > 0 ? x : self.width - x, y: self.dockSpace.frame.maxY - 6 - 11)
        }
        return chat
    }

    /// What a bot ran for an answer. It stays current while it is open.
    private func openCommands(of message: String, at command: String?, in conversation: Conversation) {
        guard presentedViewController == nil, movement == nil, pull == nil, model.dictation?.phase != .held else { return }
        view.endEditing(true)
        let page = UIHostingController(rootView: RanPage(model: model, conversation: conversation, message: message, command: command) { [weak self] in self?.dismiss(animated: true) })
        page.view.backgroundColor = Look.raised
        page.sheetPresentationController?.detents = [.medium(), .large()]
        page.sheetPresentationController?.prefersGrabberVisible = true
        page.sheetPresentationController?.preferredCornerRadius = 34
        present(page, animated: true)
    }

    /// What belongs to a bot comes up from below, as the system's own sheet, so it follows the finger down again.
    private func openPage(of conversation: Conversation) {
        guard presentedViewController == nil, movement == nil, pull == nil, model.dictation?.phase != .held else { return }
        let facts = model.household.facts[conversation.id], isExample = model.household.isExample
        view.endEditing(true)
        let close: () -> Void = { [weak self] in self?.dismiss(animated: true) }
        if conversation.beside != nil {
            let page = UIHostingController(rootView: BesidePage(model: model, conversation: conversation, close: close))
            page.view.backgroundColor = Look.raised
            page.sheetPresentationController?.detents = [.medium(), .large()]
            page.sheetPresentationController?.prefersGrabberVisible = true
            page.sheetPresentationController?.preferredCornerRadius = 34
            return present(page, animated: true)
        }
        var grow: (Bool) -> Void = { _ in }
        let page = UIHostingController(rootView: BotPage(model: model, conversation: conversation, facts: facts, grow: { grow($0) }, open: { [weak self] id in
            self?.dismiss(animated: true) { self?.model.openBeside(id) }
        }, close: close))
        page.view.backgroundColor = Look.raised
        page.modalPresentationStyle = .pageSheet
        let measure = UIHostingController(rootView: BotPageContent(conversation: conversation, facts: facts, isExample: isExample, besides: model.household.besides.filter { $0.bot == conversation.id }, own: model.household.owns[conversation.id], models: model.household.models, close: {}, press: {})
            .environment(\.dynamicTypeSize, DynamicTypeSize(traitCollection.preferredContentSizeCategory) ?? .large))
        measure.safeAreaRegions = []
        let height = ceil(measure.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        if let sheet = page.sheetPresentationController {
            let own = UISheetPresentationController.Detent.custom { min(height, $0.maximumDetentValue) }
            sheet.detents = [own]
            grow = { [weak sheet] large in sheet?.animateChanges { sheet?.detents = [large ? .large() : own] } }
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 34
        }
        present(page, animated: true)
    }

    private func page(_ id: String?) -> UIView? { id.flatMap { chats[$0]?.view } }

    /// `x`: how far a page is from its place, forward. That is to the left where people read from the right, and nothing else here has to know.
    private func shift(_ page: UIView, _ x: CGFloat) { page.transform = CGAffineTransform(translationX: x * view.way, y: 0) }
    private func shifted(_ page: UIView) -> CGFloat { page.transform.tx * view.way }
    /// The same for a finger.
    private func moved(_ pan: UIPanGestureRecognizer) -> CGFloat { pan.translation(in: view).x * view.way }
    private func speed(_ pan: UIPanGestureRecognizer) -> CGFloat { pan.velocity(in: view).x * view.way }
    /// The page starts where it is, not with a jump. What a busy phone hands over all at once still counts as moved:
    /// the recognizer itself forgets all that came before its `.began` is told, so it counts from where the finger came down.
    private func starts(_ pan: UIPanGestureRecognizer) {
        pan.setTranslation(CGPoint(x: Swipe.sinceSeen((pan.location(in: view).x - cameDown.x) * view.way) * view.way, y: 0), in: view)
    }

    /// Moves pages to their places, from wherever they are, at the speed the finger left them.
    private func move(_ places: [(UIView, CGFloat)], over time: TimeInterval, speed: CGFloat = 0, then: @escaping () -> Void) {
        whenMoved = then
        guard !Motion.isCalm, let first = places.first else {
            places.forEach { shift($0.0, $0.1) }
            finishMoving()
            return
        }
        let left = first.1 - shifted(first.0)
        let spring = UISpringTimingParameters(dampingRatio: 1, initialVelocity: CGVector(dx: abs(left) > 1 ? max(-30, min(30, speed / left)) : 0, dy: 0))
        let movement = UIViewPropertyAnimator(duration: time, timingParameters: spring)
        movement.isUserInteractionEnabled = true
        movement.addAnimations {
            places.forEach { self.shift($0.0, $0.1) }
            self.setNeedsStatusBarAppearanceUpdate()
        }
        movement.addCompletion { [weak self] _ in self?.finishMoving() }
        self.movement = movement
        movement.startAnimation()
    }

    private func finishMoving() {
        movement = nil
        let done = whenMoved
        whenMoved = nil
        done?()
        setNeedsStatusBarAppearanceUpdate()
    }

    /// Something new begins while pages still move: they are where they were going.
    private func settle() {
        guard let movement else { return }
        movement.stopAnimation(false)
        movement.finishAnimation(at: .end)
    }

    /// Only what can be seen is drawn, and only that is there for VoiceOver.
    private func hideTheRest() {
        guard pull == nil, movement == nil else { return }
        home.view.isHidden = model.current != nil
        for (id, chat) in chats {
            chat.view.isHidden = id != model.current
            if chat.view.isHidden { chat.view.transform = .identity }
        }
        conversationsChanged()
        shift(home.view, model.current == nil ? 0 : Swipe.under(share: 0, width: width))
        UIAccessibility.post(notification: .screenChanged, argument: page(model.current) ?? home.view)
    }

    /// Where the task or session on screen was opened from. Nil is Home.
    private var behind: String?
    /// One is on screen. It can be gone already when its page leaves.
    private var showsBeside = false
    private func isBeside(_ id: String?) -> Bool { model.under(id) != nil }
    /// What is under the page on screen.
    private var back: String? { isBeside(model.current) ? behind.flatMap(model.conversation)?.id : nil }
    private func goBack() { model.open(back) }

    private func go(to id: String?, speed: CGFloat = 0, pulled: Bool = false) {
        if !pulled { settle() }
        let was = model.current
        guard was != id else { return }
        let old = page(was), leavesBeside = showsBeside
        showsBeside = isBeside(id)
        if showsBeside, !leavesBeside { behind = was }
        if let id, let conversation = model.conversation(id) {
            let chat = self.chat(conversation)
            chat.view.isHidden = false
            Motion.with(Motion.panel) { model.went(to: id) }
            chat.setCovered(covered)
            chat.view.layoutIfNeeded()
            chat.willShow(enters: was == nil)
            if showsBeside, !leavesBeside {
                let under = old ?? home.view!
                pages.bringSubviewToFront(chat.view)
                under.isHidden = false
                shift(chat.view, width)
                move([(chat.view, 0), (under, Swipe.under(share: 0, width: width))], over: 0.32) { [weak self] in self?.hideTheRest() }
            } else if leavesBeside, id == behind, let old {
                if !pulled { shift(chat.view, Swipe.under(share: 0, width: width)) }
                move([(old, width), (chat.view, 0)], over: 0.28, speed: speed) { [weak self] in self?.hideTheRest() }
            } else if let old {
                let ahead: CGFloat = position(id) > position(was) ? 1 : -1
                if !pulled { shift(chat.view, ahead * width) }
                move([(chat.view, 0), (old, -ahead * width)], over: 0.32, speed: speed) { [weak self] in self?.hideTheRest() }
            } else {
                pages.bringSubviewToFront(chat.view)
                home.view.isHidden = false
                shift(chat.view, width)
                move([(chat.view, 0), (home.view, Swipe.under(share: 0, width: width))], over: 0.36) { [weak self] in self?.hideTheRest() }
            }
        } else {
            view.endEditing(true)
            Motion.with(Motion.panel) { model.went(to: nil) }
            home.view.isHidden = false
            guard let old else { return }
            move([(old, width), (home.view, 0)], over: 0.32, speed: speed) { [weak self] in self?.hideTheRest() }
        }
    }

    private func position(_ id: String?) -> Int { model.conversations.firstIndex { $0.id == id } ?? -1 }

    // MARK: Swipes

    @objc private func pulledBack(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            // Caught on its way in, the page stays under the finger where it is.
            if let movement {
                movement.stopAnimation(true)
                self.movement = nil
                whenMoved = nil
            }
            if let settings {
                pull = .back(top: settings.view, under: pages, from: shifted(settings.view))
                pages.isHidden = false
                dockSpace.isHidden = false
            } else if let top = page(model.current) {
                var under = home.view!
                if let back, let conversation = model.conversation(back) {
                    let chat = self.chat(conversation)
                    under = chat.view
                    if under.isHidden {
                        under.isHidden = false
                        chat.willShow(enters: false)
                    }
                    chat.setCovered(covered)
                }
                under.isHidden = false
                pull = .back(top: top, under: under, from: shifted(top))
            }
            starts(pan)
            followBack(moved(pan))
        case .changed:
            followBack(moved(pan))
        case .ended:
            followBack(moved(pan))
            endBack(finishes: Swipe.finishes(distance: page(pull), speed: speed(pan), width: width), speed: speed(pan))
        case .cancelled, .failed:
            // Taken away by a call or the system: it goes back to where it was.
            endBack(finishes: false, speed: 0)
        default: break
        }
    }

    private func followBack(_ moved: CGFloat) {
        guard case .back(let top, let under, let from) = pull else { return }
        let x = max(0, from + moved)
        shift(top, x)
        shift(under, Swipe.under(share: x / width, width: width))
        if (x > Self.clock) != clockIsFree {
            clockIsFree.toggle()
            setNeedsStatusBarAppearanceUpdate()
        }
    }

    private func page(_ pull: Pull?) -> CGFloat {
        if case .back(let top, _, _) = pull { shifted(top) } else { 0 }
    }

    private func endBack(finishes: Bool, speed: CGFloat) {
        guard case .back(let top, let under, _) = pull else { return }
        pull = nil
        clockIsFree = false
        if finishes {
            if settings != nil { leaveSettings(speed: speed) } else { go(to: back, speed: speed, pulled: true) }
        } else {
            move([(top, 0), (under, Swipe.under(share: 0, width: width))], over: 0.25, speed: speed) { [weak self] in
                guard let self else { return }
                if self.settings == nil { self.hideTheRest() } else { self.pages.isHidden = true; self.dockSpace.isHidden = true }
            }
        }
    }

    @objc private func pulledAside(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            settle()
            starts(pan)
            pull = .side(0)
            followAside(moved(pan))
        case .changed:
            followAside(moved(pan))
        case .ended, .cancelled, .failed:
            if pan.state == .ended { followAside(moved(pan)) }
            guard case .side(let x) = pull, let top = page(model.current) else { return }
            pull = nil
            let next = model.neighbor(x < 0 ? 1 : -1)
            let speed = self.speed(pan), side: CGFloat = x < 0 ? -1 : 1
            if pan.state == .ended, let next, Swipe.finishes(distance: abs(x), speed: speed * side, width: width) {
                go(to: next, speed: speed, pulled: true)
            } else {
                var places = [(top, CGFloat(0))]
                if let page = page(next) { places.append((page, x < 0 ? width : -width)) }
                move(places, over: 0.25, speed: pan.state == .ended ? speed : 0) { [weak self] in self?.hideTheRest() }
            }
        default: break
        }
    }

    private func followAside(_ moved: CGFloat) {
        guard case .side = pull, let current = model.current, let top = page(current) else { return }
        let next = model.neighbor(moved < 0 ? 1 : -1)
        let x = next == nil ? Swipe.resisted(moved) : moved
        pull = .side(x)
        shift(top, x)
        for (id, chat) in chats where id != current && id != next { chat.view.isHidden = true }
        if let next, let conversation = model.conversation(next) {
            let page = self.chat(conversation)
            if page.view.isHidden {
                page.view.isHidden = false
                // What came in while nobody looked is there before the page is.
                page.willShow(enters: false)
            }
            page.setCovered(covered)
            shift(page.view, x + (moved < 0 ? width : -width))
        }
    }

    // MARK: Settings

    private func leaveSettings(speed: CGFloat = 0) {
        guard let settings else { return }
        pages.isHidden = false
        move([(settings.view, width), (pages, 0)], over: 0.28, speed: speed) { [weak self] in
            settings.willMove(toParent: nil)
            settings.view.removeFromSuperview()
            settings.removeFromParent()
            self?.settings = nil
            self?.dockSpace.isHidden = false
            self?.setNeedsStatusBarAppearanceUpdate()
        }
    }

    /// How far a chat has to be pulled aside until the clock stands on what is under it.
    private static let clock: CGFloat = 70
    private var clockIsFree = false

    override var preferredStatusBarStyle: UIStatusBarStyle {
        if settings == nil, !clockIsFree, let open = model.openConversation { return open.bot.color.takesDarkWords ? .darkContent : .lightContent }
        return .default
    }

    override func accessibilityPerformEscape() -> Bool {
        if settings != nil { closeSettings() } else if model.current != nil { goBack() } else { return false }
        return true
    }
}

extension RootController: Stage {
    func open(_ conversation: String?) { go(to: conversation) }

    func show(_ conversation: String) {
        // What was written in a sheet and isn't saved yet stays, over the chat.
        let over = sequence(first: self as UIViewController, next: \.presentedViewController).dropFirst()
        if !over.contains(where: { $0.isModalInPresentation || $0 is UIAlertController }), presentedViewController?.isBeingDismissed == false { dismiss(animated: true) }
        if settings != nil {
            closeSettings()
            settle()
        }
        go(to: conversation)
    }

    func openSettings() { openSettings([]) }
    func openSettings(at place: SettingsPlace) { openSettings([place]) }
    private func openSettings(_ path: [SettingsPlace]) {
        settle()
        guard settings == nil else { return }
        let settings = UIHostingController(rootView: SettingsView(model: model, path: path, close: { [weak self] in self?.closeSettings() }, deeper: { [weak self] in self?.settingsAreDeep = $0 }))
        settingsAreDeep = !path.isEmpty
        self.settings = settings
        add(settings, to: view)
        settings.safeAreaRegions = .all // the pages behind its rows have bars and a keyboard
        settings.view.backgroundColor = Look.page
        place(settings.view, in: view.bounds)
        settings.view.layoutIfNeeded()
        shift(settings.view, width)
        move([(settings.view, 0), (pages, Swipe.under(share: 0, width: width))], over: 0.34) { [weak self] in
            self?.pages.isHidden = true
            self?.dockSpace.isHidden = true
            UIAccessibility.post(notification: .screenChanged, argument: settings.view)
        }
    }

    func openPlan(at place: PlanPlace) {
        guard presentedViewController == nil, movement == nil, pull == nil, model.dictation?.phase != .held else { return }
        view.endEditing(true)
        let page = UIHostingController(rootView: PlanPages(model: model, root: place, open: { [weak self] chat in
            self?.dismiss(animated: true) { self?.model.openTapped(chat) }
        }, close: { [weak self] in self?.dismiss(animated: true) }))
        page.view.backgroundColor = Look.page
        page.sheetPresentationController?.preferredCornerRadius = 34
        present(page, animated: true)
    }

    func closeSettings() {
        settle()
        dockSpace.isHidden = false
        leaveSettings()
    }

    func dockChanged() {
        guard let current = model.current, let chat = chats[current] else { return }
        // Not while the page is still on its way: it has its place already.
        if movement != nil {
            chat.setCovered(covered)
        } else {
            Motion.animate(0.3) { chat.setCovered(self.covered) }
        }
    }

    func conversationsChanged() {
        for (id, chat) in chats where model.conversation(id) == nil && !(movement != nil && !chat.view.isHidden) {
            chat.willMove(toParent: nil)
            chat.view.removeFromSuperview()
            chat.removeFromParent()
            chats[id] = nil
        }
    }

    func buzz(strong: Bool) {
        (strong ? strongTick : lightTick).impactOccurred()
        strongTick.prepare()
    }

    func tell(_ text: String, settings: Bool) {
        let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: .understood), style: .default))
        if settings {
            alert.addAction(UIAlertAction(title: String(localized: "Open Settings"), style: .default) { _ in
                if let place = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(place) }
            })
        }
        front.present(alert, animated: true)
    }

    /// What lies over everything else.
    private var front: UIViewController {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    func pick(_ from: PickFrom, for conversation: String) {
        Picking.show(from, over: front) { [weak self] count, get in self?.model.attach(count: count, to: conversation, get) }
    }
    func pickPicture(_ from: PickFrom, _ picked: @escaping (@escaping () async -> Picked?) -> Void) {
        Picking.show(from, over: front, onePicture: true) { _, get in picked { await get().files.first } }
    }

    func look(at file: URL, _ attached: Attached) { FileLook.show(file, attached, over: front) }
}

extension RootController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        // A page can't leave under a finger that is talking.
        if model.dictation?.phase == .held { return false }
        // A busy phone can hand over a quick swipe all at once, and then it has no speed yet.
        var speed = pan.velocity(in: view)
        if speed == .zero { speed = pan.translation(in: view) }
        if speed == .zero { speed = CGPoint(x: pan.location(in: view).x - cameDown.x, y: pan.location(in: view).y - cameDown.y) }
        guard abs(speed.x) > abs(speed.y) else { return false }
        if pan === sidePan {
            let y = pan.location(in: dockSpace).y
            return model.current != nil && !isBeside(model.current) && !model.isWriting && !model.choosing && model.dictation == nil && y > dockSpace.bounds.height - model.composerHeight
        }
        guard speed.x * view.way > 0, settings != nil || model.current != nil else { return false }
        if settings != nil, settingsAreDeep { return false }
        let at = pan.location(in: view)
        return settings != nil || !dockTakes(view.convert(at, to: dockSpace)) && !scrollsBack(at)
    }

    /// A wide table or a line of code scrolls first.
    private func scrollsBack(_ point: CGPoint) -> Bool {
        var under = view.hitTest(point, with: nil)
        while let view = under {
            if let scroll = view as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1,
               scroll.way > 0 ? scroll.contentOffset.x > 0 : scroll.contentOffset.x < scroll.contentSize.width - scroll.bounds.width { return true }
            under = view.superview
        }
        return false
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if recognizer === backPan || recognizer === sidePan, recognizer.numberOfTouches == 0 { cameDown = touch.location(in: view) }
        return true
    }

    /// Scrolling waits until it is clear that the finger doesn't go sideways. Both decide after the same few points.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        if recognizer === backPan { return other is UIPanGestureRecognizer && other.view is UIScrollView }
        // A finger that rests on the message box opens the keyboard. After a busy moment its time can be up before the phone
        // sees that it moved, so that waits for the swipe too. Once the person writes, there is no swipe to wait for.
        return recognizer === sidePan && !model.isWriting && other is UILongPressGestureRecognizer && other.view is UITextView
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer === touches || other === touches
    }
}

/// Hosted screens get the safe area from the model, so that a page doesn't change its layout while it moves.
@MainActor private protocol FreeOfSafeArea { func leaveSafeAreaToModel() }
extension UIHostingController: FreeOfSafeArea {
    fileprivate func leaveSafeAreaToModel() { safeAreaRegions = [] }
}

/// Sees when another finger comes down. It never takes a touch from anyone.
private final class TouchWatcher: UIGestureRecognizer {
    var second: () -> Void = {}
    var counted: (Int) -> Void = { _ in }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let down = self.down(event)
        counted(down)
        if down > 1 { second() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { endIfLast(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { endIfLast(event) }

    private func down(_ event: UIEvent) -> Int {
        event.allTouches?.count { $0.phase != .ended && $0.phase != .cancelled } ?? 0
    }

    private func endIfLast(_ event: UIEvent) {
        let down = self.down(event)
        counted(down)
        if down == 0 { state = .failed }
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
