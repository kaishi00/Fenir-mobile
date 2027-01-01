import Foundation

/// How a part of a drawn face stands at one moment. The same movements as in Fenir's `packages/web/src/faces/drawn.css`.
struct Pose: Equatable, Sendable {
    enum Mood: Equatable, Sendable { case sleeps, awake, thinks, works, needsYou }

    var x = 0.0
    var y = 0.0
    /// In degrees.
    var turn = 0.0
    var wide = 1.0
    var high = 1.0
    /// What it turns and grows about. Nil: its own middle.
    var about: CGPoint? = CGPoint(x: 100, y: 100)
    var opacity = 1.0

    /// Nil for a part that isn't shown. `time`: in seconds, nil where nothing moves.
    init?(_ classes: Set<String>, _ mood: Mood, at time: Double?) {
        let has = classes.contains
        if mood == .sleeps ? has("eyes") || has("on") : has("shut") || has("off") { return nil }
        if mood == .needsYou ? has("bud") : has("bloom") { return nil }
        if has("head") {
            about = CGPoint(x: 100, y: 170)
            if mood == .needsYou { wide = 1.05; high = 1.05 }
        }
        if has("look"), mood == .thinks { x = 2; y = -4 }
        guard let time, mood != .sleeps else { return }

        /// From 0 to 1 and back, softly.
        func wave(_ seconds: Double) -> Double { 0.5 - 0.5 * cos(time / seconds * 2 * .pi) }
        /// How far it is, from 0 to 1.
        func way(_ seconds: Double) -> Double { (time / seconds).truncatingRemainder(dividingBy: 1) }
        /// Between what it has at some points of the way.
        func between(_ way: Double, _ points: [(at: Double, Double)]) -> Double {
            guard let next = points.firstIndex(where: { $0.at >= way }), next > 0 else { return points[0].1 }
            let (a, b) = (points[next - 1], points[next]), part = (way - a.at) / (b.at - a.at)
            return a.1 + (b.1 - a.1) * part * part * (3 - 2 * part)
        }
        func drift(_ seconds: Double) { x += -10 + 24 * wave(2 * seconds) }

        for part in classes {
            switch part {
            case "head":
                switch mood {
                case .thinks: turn = -5 + 10 * wave(2.6)
                case .works: y = 5 * wave(0.9)
                case .needsYou:
                    let w = way(3.4)
                    wide = between(w, [(0, 1.05), (0.7, 1.05), (0.77, 1.13), (0.91, 1.13), (1, 1.05)])
                    high = wide
                    turn = between(w, [(0, 0), (0.7, 0), (0.77, -5), (0.84, 5), (0.91, -2), (1, 0)])
                case .sleeps, .awake: break
                }
            case "eyes": about = nil; high = between(way(5), [(0, 1), (0.95, 1), (0.975, 0.06), (1, 1)])
            case "look" where mood == .works:
                let w = way(1.6)
                x = w < 0.8 ? -3.5 + 7 * w / 0.8 : 3.5 - 7 * (w - 0.8) / 0.2
                y = 3
            case "call" where mood == .needsYou: about = nil; wide = 1 + 0.2 * wave(1.2); high = wide
            case "beat": about = nil; wide = 1 + 0.2 * wave(0.8); high = wide
            case "sea", "needle": drift(5)
            case "clouds": drift(14)
            case "twinkle": opacity = 1 - 0.65 * wave(6.8)
            case "glow": opacity = 1 - 0.65 * wave(5.2)
            case "bubbles": y = -14 * wave(4)
            case "smoke": x = 4 * wave(4); y = -5 * wave(4)
            case "sparks": y = 16 - 38 * way(1.5); opacity = min(5 * way(1.5), 1.25 * (1 - way(1.5)))
            case "rain":
                let w = way(0.9)
                x = 4 - 8 * w
                y = -12 + 24 * w
                opacity = between(w, [(0, 0), (0.3, 1), (0.7, 1), (1, 0)])
            case "light": opacity = mood == .needsYou ? 1 - 0.75 * wave(1.2) : 1 - 0.16 * wave(2.6)
            case "waves": opacity = 1 - 0.75 * wave(1.3)
            case "flame": about = CGPoint(x: 100, y: 150); high = 1 + 0.35 * wave(1)
            case "tail": about = CGPoint(x: 150, y: 196); turn = -9 * wave(2.8)
            case "arm": about = CGPoint(x: has("b") ? 122 : 78, y: 150); turn = (has("b") ? 9 : -9) * wave(3.2)
            case "beam":
                about = CGPoint(x: 110, y: 52)
                if mood == .needsYou {
                    opacity = way(0.9) < 0.5 ? 1 : 0.25
                } else {
                    let w = way(mood == .works ? 2.4 : 6)
                    wide = between(w, [(0, 1), (0.3, 0.45), (0.45, 0.3), (0.55, 0.3), (0.7, 0.45), (1, 1)])
                    opacity = between(w, [(0, 1), (0.3, 0.5), (0.45, 0), (0.55, 0), (0.7, 0.5), (1, 1)])
                }
            default: break
            }
        }
    }
}
