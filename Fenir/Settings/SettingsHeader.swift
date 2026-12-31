import CoreGraphics

/// Settings' header folds up with the scrolling. Everything follows from the scroll position alone, so it runs
/// backwards the same way and never lags behind the finger. Numbers: the prototype's notes, "Settings' header".
struct SettingsFold: Equatable {
    static let travel: CGFloat = 108
    let scrolled: CGFloat
    let top: CGFloat
    let width: CGFloat

    /// 0 open, 1 folded.
    var share: CGFloat { min(1, max(0, scrolled / Self.travel)) }
    private var pulled: CGFloat { max(0, -scrolled) }

    var height: CGFloat { max(top + 52, top + 160 - scrolled) }
    var circle: CGFloat { 76 + (34 - 76) * (1 - pow(1 - share, 1.5)) }
    var circleStretch: CGFloat { 1 + pulled / 500 }
    /// Sideways first and up later, so the circle passes under the title.
    var circleCenter: CGPoint {
        let along = 1 - pow(1 - pow(share, 1.25), 2.1)
        return CGPoint(x: 62 + (width - 30 - 62) * along, y: top + 96 + (22 - 96) * share + pulled * 0.6)
    }
    var nameShift: CGFloat { scrolled >= 0 ? -scrolled * 0.7 : pulled * 0.6 }
    var nameOpacity: CGFloat { max(0, 1 - share * 4.4) }
    var roleOpacity: CGFloat { max(0, 1 - share * 7) }
    var roundCorner: CGFloat { 84 + (30 - 84) * share }
    var sharpCorner: CGFloat { 12 + (8 - 12) * share }

    /// Let go halfway, and it goes on to the nearer end.
    static func rest(for target: CGFloat) -> CGFloat {
        guard target > 0, target < travel else { return target }
        return target < travel * 0.45 ? 0 : travel
    }
}
