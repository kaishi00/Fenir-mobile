import SwiftUI

/// Giving a bot a picture of one's own: pick a photo, a GIF or a video, and which part of it. As in Fenir's web app.
struct PicturePage: View {
    let model: AppModel
    let bot: String
    @State private var source: PickedPicture?
    @State private var isOpening = false
    @State private var problem: String?
    @State private var saved = 0
    /// Rises with each pick and when the page goes, so that what comes late doesn't count.
    @State private var turn = 0
    /// Of going back to a drawn face, the same until Fenir says that it has it.
    @State private var removal = UUID().uuidString
    @State private var removing = Trying()

    var body: some View {
        ScrollView {
            if let source {
                PictureChooser(source: source, give: { try await caring().give($0, to: bot) }, done: { saved += 1; drop() }, back: drop).id(source.file)
            } else {
                VStack(spacing: 0) {
                    if let bot = model.conversation(bot)?.bot { Avatar(bot: bot, size: 132, awake: true, moves: true).padding(.top, 12).padding(.bottom, 18) }
                    Text("A photo, a GIF, or a part of a video.").font(.fenir(.text, 15)).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                    Go(title: isOpening ? "Opening it" : "Choose from your photos", busy: "Saving it", trying: removing, isOff: isOpening) { pick(.photos) }
                    Quiet(title: "Choose a file") { pick(.files) }.disabled(isOpening || removing.isBusy)
                    if model.household.owns[bot]?.hasPicture == true {
                        Quiet(title: "Go back to a drawn face") {
                            removing.go { try await caring().takePicture(from: bot, id: removal); removal = UUID().uuidString; saved += 1 }
                        }
                        .disabled(isOpening || removing.isBusy)
                    }
                    if let problem = problem ?? removing.problem { Problem(text: problem) }
                }
                .padding(.horizontal, 24).padding(.bottom, 32)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.raised)
        .navigationTitle(Text(.picture))
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: saved)
        // A swipe down isn't meant to throw away what was chosen.
        .interactiveDismissDisabled(source != nil)
        .onDisappear(perform: drop)
    }

    private func caring() throws -> any Caring {
        guard let caring = model.household.caring else { throw NoAnswer() }
        return caring
    }

    private func pick(_ from: PickFrom) {
        (problem, removing.problem) = (nil, nil)
        model.stage?.pickPicture(from) { get in
            turn += 1
            let mine = turn
            isOpening = true
            Task {
                let picked = await get(), opened = if let picked { try? await PickedPicture.open(picked) } else { PickedPicture?.none }
                guard mine == turn else {
                    for file in [picked?.file, opened?.file].compactMap(\.self) { try? FileManager.default.removeItem(at: file) }
                    return
                }
                isOpening = false
                source = opened
                if opened == nil {
                    if let picked { try? FileManager.default.removeItem(at: picked.file) }
                    say(String(localized: "This phone can’t open that. A photo, a GIF or an MP4 works."))
                }
            }
        }
    }

    private func say(_ why: String) {
        problem = why
        AccessibilityNotification.Announcement(why).post()
    }

    private func drop() {
        turn += 1
        isOpening = false
        if let source { try? FileManager.default.removeItem(at: source.file) }
        source = nil
    }
}

private struct Problem: View {
    let text: String
    var body: some View { Text(verbatim: text).font(.fenir(.medium, 15)).foregroundStyle(Color.broken).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 14) }
}

/// The part of it that will be the face, in the shape of one. A finger moves it, two make it larger, and so do the sliders and VoiceOver.
struct PictureChooser: View {
    let source: PickedPicture
    let give: (OwnPicture) async throws -> Void
    let done: () -> Void
    let back: () -> Void
    @State private var part: PicturePart
    @State private var from = 0.0
    @State private var long: Double
    @State private var far: Double?
    @State private var isSending = false
    @State private var problem: String?
    @State private var work: Task<Void, Never>?
    /// What was made, until Fenir has it. Another try sends the same one, unless something else was chosen.
    @State private var made: (own: OwnPicture, of: [Double])?
    @State private var dragged = CGSize.zero
    @State private var pinched = 1.0
    @GestureState private var isTouched = false
    @Environment(\.accessibilityReduceMotion) private var calm

    private static let side = 264.0

    init(source: PickedPicture, give: @escaping (OwnPicture) async throws -> Void, done: @escaping () -> Void, back: @escaping () -> Void) {
        (self.source, self.give, self.done, self.back) = (source, give, done, back)
        _part = State(initialValue: PicturePart(wide: source.size.width, high: source.size.height))
        _long = State(initialValue: Self.toEnd(min(source.seconds, 10), source.seconds))
    }

    private var isBusy: Bool { far != nil || isSending }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            stage.frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 10)
            Group {
                slider(.zoom, value: Binding { part.zoom } set: { part.move(closer: $0 / part.zoom) }, in: 1...PicturePart.closest, says: part.zoom.formatted(.percent.precision(.fractionLength(0))))
                if case .film = source.kind, source.seconds > 0.6 {
                    slider(.length, value: Binding { long } set: { long = Self.toEnd($0, source.seconds); from = min(from, source.seconds - long) }, in: 0.5...source.seconds, says: Self.inWords(long))
                    if source.seconds - long > 0.1 {
                        slider("Begins at", value: Binding { from } set: { from = Self.toEnd($0, source.seconds - long) }, in: 0...(source.seconds - long), says: Self.inWords(from))
                    }
                    if long > OwnPicture.smooth { Text("The longer it is, the less smoothly it moves.").font(.fenir(.text, 14)).foregroundStyle(Color.quiet).padding(.top, 8) }
                }
            }
            .disabled(isBusy)
            Button(action: use) {
                HStack(spacing: 10) {
                    if isBusy { Sign(activity: .thinks, size: 16, tint: .page) }
                    says.font(.fenir(.strong, 17)).monospacedDigit().multilineTextAlignment(.center)
                }
                .foregroundStyle(Color.page).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 50).background(Color.ink, in: .mainButton)
            }
            .buttonStyle(Press()).disabled(isBusy).padding(.top, 20)
            Quiet(title: "Not now", press: back).frame(maxWidth: .infinity).disabled(isSending)
            if let problem { Problem(text: problem) }
        }
        .padding(.horizontal, 24).padding(.bottom, 32)
        .navigationBarBackButtonHidden(isSending)
        .onDisappear { work?.cancel() }
    }

    private var says: Text {
        if isSending { return Text("Saving it") }
        guard let far else { return Text("Use it") }
        if case .still = source.kind { return Text("Making it") }
        return Text("Making it, \(far.formatted(.percent.precision(.fractionLength(0))))")
    }

    private var stage: some View {
        let by = Self.side / part.side
        return ZStack(alignment: .topLeading) {
            Color.page
            whole.frame(width: part.wide * by, height: part.high * by).offset(x: -part.left * by, y: -part.top * by)
        }
        .frame(width: Self.side, height: Self.side, alignment: .topLeading)
        .environment(\.layoutDirection, .leftToRight) // what is in a picture doesn't turn around
        .clipShape(Cut())
        .contentShape(.rect)
        .highPriorityGesture(touch, including: isBusy ? .none : .all)
        .onChange(of: isTouched) { _, now in if !now { (dragged, pinched) = (.zero, 1) } } // also when iOS takes the finger away
        .accessibilityElement()
        .accessibilityLabel("What shows of it")
        .accessibilityValue(part.zoom.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { way in if !isBusy { part.move(closer: way == .increment ? 1.2 : 1 / 1.2) } }
        .accessibilityAction(named: "Show more of the left") { if !isBusy { part.move(right: -0.1) } }
        .accessibilityAction(named: "Show more of the right") { if !isBusy { part.move(right: 0.1) } }
        .accessibilityAction(named: "Show more of the top") { if !isBusy { part.move(down: -0.1) } }
        .accessibilityAction(named: "Show more of the bottom") { if !isBusy { part.move(down: 0.1) } }
    }

    @ViewBuilder private var whole: some View {
        switch source.kind {
        case .moving(let data) where !calm: MovingPicture(data: data, still: source.first)
        case .film: FilmPart(source: source, from: from, long: long, plays: !isBusy && !calm).background { Image(uiImage: source.first).resizable() }
        default: Image(uiImage: source.first).resizable()
        }
    }

    private var touch: some Gesture {
        DragGesture(minimumDistance: 1).onChanged { now in
            part.move(right: (dragged.width - now.translation.width) / Self.side, down: (dragged.height - now.translation.height) / Self.side)
            dragged = now.translation
        }
        .simultaneously(with: MagnifyGesture(minimumScaleDelta: 0).onChanged { now in
            part.move(closer: now.magnification / pinched)
            pinched = now.magnification
        })
        .updating($isTouched) { _, touched, _ in touched = true }
    }

    private func slider(_ title: LocalizedStringResource, value: Binding<Double>, in range: ClosedRange<Double>, says: String) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.fenir(.strong, 15)).foregroundStyle(Color.ink)
                Spacer(minLength: 12)
                Text(verbatim: says).font(.fenir(.text, 15)).monospacedDigit().foregroundStyle(Color.quiet)
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range) { Text(title) }.tint(.turn).accessibilityValue(says)
        }
        .padding(.top, 12)
    }

    /// A slider's last step may be just before the end.
    private static func toEnd(_ x: Double, _ most: Double) -> Double { most - x < 0.1 ? most : x }
    private static func inWords(_ seconds: Double) -> String { Measurement(value: seconds, unit: UnitDuration.seconds).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1)))) }

    private func use() {
        guard !isBusy else { return }
        let of = [part.left, part.top, part.zoom, from, long], had = made?.of == of ? made?.own : nil, part = part, from = from, long = long, source = source
        problem = nil
        if had == nil { far = 0 } else { isSending = true }
        work = Task {
            do {
                let own: OwnPicture
                if let had { own = had } else {
                    own = try await source.made(part, from: from, long: long, id: UUID().uuidString) { now in Task { @MainActor in if far != nil { far = now } } }
                    made = (own, of)
                }
                (far, isSending) = (nil, true)
                try await give(own)
                isSending = false
                done()
            } catch {
                (far, isSending) = (nil, false)
                if Task.isCancelled { return }
                let why = error is PickedPicture.CantOpen ? String(localized: "That didn’t work. Try another one.") : error.inWords
                problem = why
                AccessibilityNotification.Announcement(why).post()
            }
        }
    }
}
