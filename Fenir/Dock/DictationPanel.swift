import SwiftUI

/// Saying it: the bar turns into the bot, with its face over the edge and the words as they come.
struct DictationPanel: View {
    let model: AppModel
    let dictation: Dictation
    let bot: Bot
    /// 0 while it still is the bar, 1 when it is open.
    @State private var open = 0.0

    var body: some View {
        let words = bot.color.words
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Color.clear.frame(width: 80, height: 36)
                Text("To \(bot.name)").font(.fenir(.strong, 17)).lineLimit(1)
                Spacer()
                TimelineView(.periodic(from: dictation.started, by: 1)) { time in
                    Text(Duration.seconds((dictation.stopped ?? max(time.date, dictation.started)).timeIntervalSince(dictation.started).rounded(.down)).formatted(.time(pattern: .minuteSecond)))
                        .font(.fenir(.text, 15)).monospacedDigit()
                }
                .accessibilityHidden(true)
            }
            Group {
                if dictation.words.isEmpty {
                    Text(dictation.listens ? .listening : .recorded).opacity(0.6)
                } else {
                    Words(spacing: 6, line: 2) {
                        ForEach(Array(dictation.words.enumerated()), id: \.offset) { _, word in
                            Text(word).transition(.opacity)
                        }
                    }
                    // What is said has its own direction, whatever the app is read in.
                    .environment(\.layoutDirection, dictation.text.startsAtTheRight ? .rightToLeft : .leftToRight)
                    .animation(.easeOut(duration: 0.3), value: dictation.words.count)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(dictation.text)
                }
            }
            .font(.fenir(.displayMedium, 23))
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .padding(.top, 14)
            .padding(.bottom, 10)
            Wave(moves: dictation.listens && !dictation.words.isEmpty, levels: model.levels).fill(words.opacity(0.85)).frame(height: 38).accessibilityHidden(true)
            if dictation.phase == .interrupted {
                Text("Interrupted. Nothing was sent.").font(.fenir(.strong, 15)).padding(.top, 8).transition(.opacity)
                    .accessibilityAddTraits(.isStaticText)
            }
            bottomRow(words).frame(minHeight: 46).padding(.top, 8)
        }
        .foregroundStyle(words)
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(bot.color.color)
        .clipShape(Rising(open: open, from: model.dockHeight))
        .shadow(color: .black.opacity(0.3), radius: 22, y: 10)
        .overlay(alignment: .topLeading) { face }
        .onAppear { Motion.with(.spring(duration: 0.36, bounce: 0.12)) { open = 1 } }
        .onChange(of: dictation.phase) { _, now in
            if now == .interrupted { AccessibilityNotification.Announcement(String(localized: "Interrupted. Nothing was sent.")).post() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dictation")
        .accessibilityAction(.escape) { model.endDictation() }
    }

    /// It comes from where the finger is, up over the edge.
    private var face: some View {
        GeometryReader { space in
            let end = CGPoint(x: 14 + 42, y: 6)
            let start = startOfFace(panel: space.size)
            Avatar(bot: bot, size: 84, activity: dictation.listens ? .writes : .rests, awake: true, moves: true)
                .background { Cut().fill(Color.page).padding(-4) }
                .scaleEffect(0.5 + 0.5 * open)
                .position(x: start.x + (end.x - start.x) * open, y: start.y + (end.y - start.y) * open)
        }
        .allowsHitTesting(false)
    }

    private func startOfFace(panel: CGSize) -> CGPoint {
        let at = model.conversations.firstIndex { $0.bot.id == bot.id } ?? 0
        let places = Dock.Places(width: panel.width, height: model.dockHeight, count: model.conversations.count + (model.choosing ? 1 : 0))
        let inBar = model.current == nil || model.choosing ? places.slot(at + (model.choosing ? 1 : 0)) : places.inBox
        return CGPoint(x: inBar.x, y: panel.height - model.dockHeight + inBar.y)
    }

    @ViewBuilder private func bottomRow(_ words: Color) -> some View {
        if dictation.phase == .held {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Let go to send it")
                    Spacer()
                    Label("Slide up to check it first", systemImage: "arrow.up").labelStyle(.titleAndIcon)
                }
                VStack(alignment: .leading) {
                    Text("Let go to send it")
                    Label("Slide up to check it first", systemImage: "arrow.up")
                }
            }
            .font(.fenir(.medium, 15))
            .transition(.opacity)
        } else {
            // Next to each other where they fit, which longer words or larger text may not.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    cancel(words)
                    Spacer(minLength: 0)
                    if dictation.hasSomething { goOn(words) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    if dictation.hasSomething { goOn(words) }
                    cancel(words)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }

    private func cancel(_ words: Color) -> some View {
        button(.cancel, words.opacity(0.14), words) { Motion.with(.easeOut(duration: 0.17)) { model.endDictation() } }
    }

    @ViewBuilder private func goOn(_ words: Color) -> some View {
        button(.edit, words.opacity(0.14), words) { Motion.with(.easeOut(duration: 0.17)) { model.editDictation() } }
        button(.send, words, bot.color.color) { Motion.with(.easeOut(duration: 0.17)) { model.sendDictation() } }
    }

    private func button(_ title: LocalizedStringResource, _ back: Color, _ front: Color, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Text(title).font(.fenir(.strong, 16)).padding(.horizontal, 17).padding(.vertical, 8).frame(minHeight: 46)
                .foregroundStyle(front).background(back, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(Press())
    }
}

/// The panel's outline, growing up out of the bar.
struct Rising: Shape {
    var open: Double
    let from: CGFloat
    var animatableData: Double {
        get { open }
        set { open = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let height = min(from, rect.height) + max(0, rect.height - from) * open
        return UnevenRoundedRectangle(topLeadingRadius: 27, bottomLeadingRadius: 27, bottomTrailingRadius: 27, topTrailingRadius: 27 - 18 * min(1, max(0, open)))
            .path(in: CGRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height))
    }
}

/// Words one after the other, wrapped like text, each a view so that it can fade in by itself.
struct Words: Layout {
    var spacing: CGFloat
    var line: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.width, height: places.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, wide: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += tall + line
                tall = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            tall = max(tall, size.height)
            wide = max(wide, x - spacing)
        }
        return (points, wide, y + tall)
    }
}

/// How loud it is, the last moment at the end. Made up where there is no microphone.
struct Wave: View {
    let moves: Bool
    let levels: [Double]
    private var color: Color = .primary
    @Environment(\.accessibilityReduceMotion) private var calm

    init(moves: Bool, levels: [Double] = []) {
        self.moves = moves
        self.levels = levels
    }

    func fill(_ color: Color) -> Wave {
        var wave = self
        wave.color = color
        return wave
    }

    var body: some View {
        TimelineView(.animation(paused: calm || !moves)) { time in
            Canvas { context, size in
                let count = AppModel.levelCount, now = time.date.timeIntervalSinceReferenceDate
                for i in 0..<count {
                    let at = i - (count - levels.count)
                    let loud = !levels.isEmpty ? max(0.1, at >= 0 ? levels[at] : 0) : !moves ? 0.1 : calm ? 0.5 : 0.18 + 0.82 * abs(sin(now * 7 + Double(i) * 0.9) * sin(now * 3.1 + Double(i) * 0.37))
                    let height = max(4, size.height * loud)
                    let x = (size.width - 4) * Double(i) / Double(count - 1)
                    context.fill(Path(roundedRect: CGRect(x: x, y: (size.height - height) / 2, width: 4, height: height), cornerRadius: 2), with: .color(color))
                }
            }
        }
    }
}
