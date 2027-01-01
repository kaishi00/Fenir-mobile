import CoreGraphics
import Foundation

/// The way of a sent message, from where its words stood in the message box to its place in the talk.
/// It is measured from the start to wherever that place is now, so a page that moves under it does no harm.
struct Flight {
    static let time: TimeInterval = 0.42
    let message: String
    let start: CGPoint
    let began: TimeInterval

    func share(at now: TimeInterval) -> CGFloat { min(1, max(0, (now - began) / Self.time)) }

    /// How far the words still are from `goal`. Up first and sideways later, so they go in a curve.
    func left(to goal: CGPoint, at now: TimeInterval) -> CGPoint {
        let t = share(at: now)
        return CGPoint(x: (start.x - goal.x) * (1 - t * t * (3 - 2 * t)), y: (start.y - goal.y) * pow(1 - t, 3.4))
    }
}

/// The way a page still has to go. What comes in only adds to it, so nothing on the page ever jumps.
struct Glide {
    private(set) var left: CGFloat = 0

    mutating func add(_ way: CGFloat) { left += way }
    mutating func stop() { left = 0 }

    /// Returns whether there is more to go.
    mutating func go(for passed: TimeInterval) -> Bool {
        left *= exp(-passed / 0.085)
        if abs(left) < 0.3 { left = 0 }
        return left != 0
    }
}
