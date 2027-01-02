import SwiftUI

/// A bot's face, which goes along with what its bot does. A drawn one moves its own parts and closes its eyes at rest.
/// Someone's own picture moves as a whole: it nods while thinking, bobs while working, leans in when it needs the person,
/// and rests in the dark.
struct Avatar: View {
    let bot: Bot
    let size: CGFloat
    var activity: Activity = .rests
    /// At rest it is only awake where its own chat is open.
    var awake = false
    /// It is what one looks at, so a picture that moves does. Everywhere else it stands still.
    var moves = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        face
            .frame(width: size, height: size)
            .clipShape(Cut())
            .accessibilityHidden(true)
    }

    private var sleeps: Bool { !awake && (activity == .rests || activity == .hasNews) }
    private var mood: Pose.Mood {
        switch activity {
        case .rests, .hasNews: sleeps ? .sleeps : .awake
        case .thinks: .thinks
        case .writes, .works: .works
        case .needsYou: .needsYou
        }
    }

    @ViewBuilder private var face: some View {
        switch bot.face {
        case .drawn(let drawing):
            DrawnFace(drawing: drawing, mood: mood)
                .saturation(sleeps ? 0.75 : 1)
                .brightness(sleeps ? -0.1 : 0)
                .animation(.easeOut(duration: 0.5), value: sleeps)
        case .letter(let letter, let color):
            Text(verbatim: letter)
                .font(.custom(Lettering.Face.display.rawValue, fixedSize: size * 0.5))
                .foregroundStyle(color.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { color.color.overlay(Color(uiColor: Look.dark).opacity(0.72)) }
                .saturation(sleeps ? 0.6 : 1)
                .brightness(sleeps ? -0.08 : 0)
        case .picture(let picture):
            moving(picture)
        }
    }

    @ViewBuilder private func own(_ picture: UIImage) -> some View {
        if moves, !calm, let moving = bot.moving { MovingPicture(data: moving.data, still: picture).id(moving.id) } else { Image(uiImage: picture).resizable() }
    }

    @ViewBuilder private func moving(_ picture: UIImage) -> some View {
        let image = own(picture).scaledToFill()
            .scaleEffect(sleeps ? 1 : 1.06)
            .saturation(sleeps ? 0.5 : 1)
            .brightness(sleeps ? -0.14 : 0)
            .animation(.easeOut(duration: 0.5), value: sleeps)
        if calm {
            image
        } else {
            switch activity {
            case .thinks:
                image.phaseAnimator([-1.0, 1.0]) { view, side in
                    view.scaleEffect(1.12).rotationEffect(.degrees(7 * side))
                } animation: { _ in .easeInOut(duration: 0.95) }
            case .writes, .works:
                image.phaseAnimator([-1.0, 1.0]) { view, side in
                    view.scaleEffect(1.08).offset(y: size * 0.03 * side)
                } animation: { _ in .easeInOut(duration: 0.55) }
            case .needsYou:
                image.phaseAnimator(Lean.allCases) { view, lean in
                    view.scaleEffect(lean == .rest || lean == .stay ? 1 : 1.14).rotationEffect(.degrees(lean == .left ? -5 : lean == .right ? 4 : 0))
                } animation: { lean in
                    lean == .stay ? .linear(duration: 3.6) : .easeInOut(duration: 0.3)
                }
            case .rests, .hasNews:
                image
            }
        }
    }

    private enum Lean: CaseIterable { case rest, stay, close, left, right }
}

/// The small signs of what Fenir is doing. Only the ones where work is going on move.
struct Sign: View {
    let activity: Activity
    var size: CGFloat = 16
    var tint: Color?
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        switch activity {
        case .rests:
            EmptyView()
        case .hasNews:
            Circle().fill(tint ?? Color(uiColor: Look.iris)).frame(width: size * 0.6, height: size * 0.6)
        case .needsYou:
            RoundedRectangle(cornerRadius: size * 0.11).fill(tint ?? .turn)
                .frame(width: size * 0.56, height: size * 0.56).rotationEffect(.degrees(45))
                .frame(width: size, height: size)
        case .thinks, .writes, .works:
            TimelineView(.animation(minimumInterval: 1 / 30, paused: calm)) { time in
                Canvas { context, _ in
                    context.scaleBy(x: size / 16, y: size / 16)
                    draw(&context, at: calm ? 0 : time.date.timeIntervalSinceReferenceDate)
                }
            }
            .foregroundStyle(tint ?? .working)
            .frame(width: size, height: size)
        }
    }

    private func draw(_ context: inout GraphicsContext, at time: Double) {
        func bar(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ opacity: Double = 1, radius: Double = 1) {
            var part = context
            part.opacity = opacity
            part.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius), with: .foreground)
        }
        func wave(_ period: Double, _ shift: Double) -> Double { 0.5 - 0.5 * cos((time / period + shift) * 2 * .pi) }
        switch activity {
        case .thinks:
            // A third of a turn at a time.
            let turn = (time / 1.1).truncatingRemainder(dividingBy: 3), step = turn.rounded(.down), part = turn - step
            let eased = part * part * (3 - 2 * part)
            context.translateBy(x: 8, y: 8)
            context.rotate(by: .degrees(120 * (step + eased)))
            context.translateBy(x: -8, y: -8)
            for (x, y, opacity) in [(8.0, 3.2, 1.0), (3.8, 10.4, 0.65), (12.2, 10.4, 0.4)] {
                bar(x - 2.2, y - 2.2, 4.4, 4.4, opacity, radius: 2.2)
            }
        case .writes:
            let line = 2 + 8 * (0.25 + 0.75 * wave(2.6, 0))
            bar(2, 2.5, 12, 2, 0.55)
            bar(2, 10, line - 1, 2)
            bar(line + 2, 7, 2, 8)
        default:
            bar(2, 2, 3.8 + 8.2 * wave(1.9, 0.5), 2)
            bar(2, 7, 3.8 + 8.2 * wave(1.9, 0.17), 2)
            bar(2, 12, 3.8 + 8.2 * wave(1.9, 0.83), 2)
        }
    }
}

extension Activity {
    /// What a chat's header and VoiceOver say about it.
    func words(role: String) -> String {
        switch self {
        case .rests: role
        case .thinks: String(localized: .thinking)
        case .writes: String(localized: .writing)
        case .works(let what): what
        case .needsYou: String(localized: "Needs you")
        case .hasNews: String(localized: .new)
        }
    }
}
