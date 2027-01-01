import SwiftUI

/// A drawn face, whose own parts go along with what its bot does. It is drawn again and again only while the bot does something.
struct DrawnFace: View {
    let drawing: Drawing
    let mood: Pose.Mood
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let isStill = calm || mood == .sleeps || mood == .awake
        TimelineView(.animation(minimumInterval: 1 / 30, paused: isStill)) { time in
            Canvas { context, size in
                context.scaleBy(x: size.width / 200, y: size.height / 200)
                draw(drawing.parts, in: context, at: isStill ? nil : time.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func draw(_ parts: [Drawing.Part], in context: GraphicsContext, at time: Double?) {
        for part in parts {
            guard let pose = Pose(part.classes, mood, at: time) else { continue }
            var own = context
            own.opacity *= part.opacity * pose.opacity
            if let about = pose.about ?? part.middle {
                own.translateBy(x: about.x + pose.x, y: about.y + pose.y)
                own.rotate(by: .degrees(pose.turn))
                own.scaleBy(x: pose.wide, y: pose.high)
                own.translateBy(x: -about.x, y: -about.y)
            }
            switch part.kind {
            case .group(let parts):
                // As one picture, or what lies on top of each other in it would shine through.
                if own.opacity < 1 { own.drawLayer { draw(parts, in: $0, at: time) } } else { draw(parts, in: own, at: time) }
            case .shape(let shape):
                let path = Path(shape.outline)
                if let fill = shape.fill { own.fill(path, with: .color(fill.color)) }
                if let stroke = shape.stroke { own.stroke(path, with: .color(stroke.color), style: StrokeStyle(lineWidth: shape.width, lineCap: shape.roundEnds ? .round : .butt)) }
            }
        }
    }
}

private extension Path {
    init(_ outline: [Drawing.Line]) {
        self.init()
        for line in outline {
            switch line {
            case .move(let p): move(to: p)
            case .line(let p): addLine(to: p)
            case .curve(let a, let b, let p): addCurve(to: p, control1: a, control2: b)
            case .close: closeSubpath()
            }
        }
    }
}
