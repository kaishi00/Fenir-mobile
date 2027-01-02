import CoreGraphics

/// What a finger that let go meant. Distances are in points, speeds in points a second,
/// both positive in the direction that would finish the swipe.
enum Swipe {
    static let farEnough = 0.36
    static let fast: CGFloat = 350

    static func finishes(distance: CGFloat, speed: CGFloat, width: CGFloat) -> Bool {
        if speed < -300 { return false } // turned around
        return distance > width * farEnough || (distance > 30 && speed > fast)
    }

    /// How far a finger had to go until it was seen as a swipe.
    static let seen: CGFloat = 10

    /// What a finger moved beyond that when the swipe begins. It is next to nothing, unless a busy phone hands over much of the swipe at once.
    static func sinceSeen(_ moved: CGFloat) -> CGFloat { moved < 0 ? min(0, moved + seen) : max(0, moved - seen) }

    /// Past the first or the last bot the page follows, but heavily.
    static func resisted(_ distance: CGFloat) -> CGFloat { distance * 0.22 }

    /// How a page under another one stands while the one above is `share` of the way out.
    static func under(share: CGFloat, width: CGFloat) -> CGFloat {
        -0.24 * width * (1 - min(1, max(0, share)))
    }
}
