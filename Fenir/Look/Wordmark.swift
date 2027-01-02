import SwiftUI

/// Fenir's logo and name, for the pages before anyone is signed in. The logo's two strokes light up in turn while Fenir checks something.
struct Wordmark: View {
    var height: CGFloat = 44
    var thinks = false
    @Environment(\.accessibilityReduceMotion) private var calm

    /// What of the drawing is filled: 801 by 192 in a sheet of 896 by 256.
    private static let drawn = CGRect(x: 46, y: 32, width: 801, height: 192)

    var body: some View {
        TimelineView(.animation(paused: !thinks || calm)) { time in
            Canvas { context, _ in
                let scale = height / Self.drawn.height
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -Self.drawn.minX, y: -Self.drawn.minY)
                draw(in: context, at: thinks && !calm ? time.date.timeIntervalSinceReferenceDate : nil)
            }
        }
        .frame(width: height * Self.drawn.width / Self.drawn.height, height: height)
        // A name is never turned around.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, at time: Double?) {
        func light(_ shift: Double) -> Double { time.map { 0.65 + 0.35 * cos(($0 / 1.6 + shift) * 2 * .pi) } ?? 1 }
        // The logo is drawn four times as large.
        var logo = context
        logo.translateBy(x: 4, y: 0)
        logo.scaleBy(x: 0.25, y: 0.25)
        logo.opacity = light(0)
        logo.fill(Self.upper, with: .linearGradient(Gradient(colors: Look.upperStroke), startPoint: CGPoint(x: 380, y: 390), endPoint: CGPoint(x: 860, y: 130)))
        logo.opacity = light(0.5)
        logo.fill(Self.lower, with: .linearGradient(Gradient(colors: Look.lowerStroke), startPoint: CGPoint(x: 235, y: 880), endPoint: CGPoint(x: 640, y: 440)))
        context.stroke(Self.letters, with: .color(.ink), lineWidth: 20.5)
        context.fill(Path(ellipseIn: CGRect(x: 720.5, y: 38.5, width: 27, height: 27)), with: .color(.ink))
    }

    private static let upper = Path { path in
        path.move(to: CGPoint(x: 360, y: 384))
        path.addLine(to: CGPoint(x: 388, y: 310))
        path.addCurve(to: CGPoint(x: 640, y: 128), control1: CGPoint(x: 436, y: 186), control2: CGPoint(x: 520, y: 128))
        path.addLine(to: CGPoint(x: 912, y: 128))
        path.addCurve(to: CGPoint(x: 740, y: 288), control1: CGPoint(x: 866, y: 246), control2: CGPoint(x: 826, y: 288))
        path.addLine(to: CGPoint(x: 632, y: 288))
        path.addCurve(to: CGPoint(x: 530, y: 358), control1: CGPoint(x: 580, y: 288), control2: CGPoint(x: 548, y: 312))
        path.addLine(to: CGPoint(x: 520, y: 384))
        path.closeSubpath()
    }

    private static let lower = Path { path in
        path.move(to: CGPoint(x: 168, y: 896))
        path.addLine(to: CGPoint(x: 268, y: 630))
        path.addCurve(to: CGPoint(x: 520, y: 448), control1: CGPoint(x: 318, y: 506), control2: CGPoint(x: 400, y: 448))
        path.addLine(to: CGPoint(x: 736, y: 448))
        path.addCurve(to: CGPoint(x: 564, y: 608), control1: CGPoint(x: 690, y: 566), control2: CGPoint(x: 650, y: 608))
        path.addLine(to: CGPoint(x: 510, y: 608))
        path.addCurve(to: CGPoint(x: 410, y: 678), control1: CGPoint(x: 460, y: 608), control2: CGPoint(x: 428, y: 632))
        path.addLine(to: CGPoint(x: 328, y: 896))
        path.closeSubpath()
    }

    /// The middle of the strokes that the letters are written with.
    private static let letters = Path { path in
        func line(_ x: CGFloat, _ y: CGFloat, _ toX: CGFloat, _ toY: CGFloat) {
            path.move(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: toX, y: toY))
        }
        // f
        line(374, 208, 374, 88)
        path.addCurve(to: CGPoint(x: 407, y: 43), control1: CGPoint(x: 374, y: 56), control2: CGPoint(x: 385, y: 43))
        path.addCurve(to: CGPoint(x: 430, y: 48), control1: CGPoint(x: 415, y: 43), control2: CGPoint(x: 423, y: 45))
        line(346, 96, 426, 96)
        // e: its bar, and from there around the top to where it stays open, on an oval of 52.5 by 56.5.
        line(451, 152, 555, 152)
        for step in 1...60 {
            let angle = (1.51 - Double(step) / 60 * (360 + 1.51 - 31.46)) * .pi / 180
            path.addLine(to: CGPoint(x: 502.52 + 52.5 * cos(angle), y: 150.51 + 56.5 * sin(angle)))
        }
        // n
        line(594, 208, 594, 96)
        path.move(to: CGPoint(x: 594, y: 144))
        path.addCurve(to: CGPoint(x: 642, y: 92.5), control1: CGPoint(x: 594, y: 112), control2: CGPoint(x: 614, y: 92.5))
        path.addCurve(to: CGPoint(x: 686, y: 139.5), control1: CGPoint(x: 670, y: 92.5), control2: CGPoint(x: 686, y: 111.5))
        path.addLine(to: CGPoint(x: 686, y: 208))
        // i and r
        line(734, 208, 734, 96)
        line(786, 208, 786, 96)
        path.move(to: CGPoint(x: 786, y: 150))
        path.addCurve(to: CGPoint(x: 846, y: 96), control1: CGPoint(x: 786, y: 114), control2: CGPoint(x: 806, y: 95))
    }
}
