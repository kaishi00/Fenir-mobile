import Foundation

/// Which part of a picture becomes a bot's face. The same as in Fenir's web app: the middle never leaves what there is to see.
struct PicturePart: Equatable, Sendable {
    /// As wide and high as the picture, in any measure.
    let wide: Double, high: Double
    /// 1 is as much as fits into a square.
    private(set) var zoom = 1.0
    private var x: Double, y: Double

    static let closest = 6.0

    init(wide: Double, high: Double) { (self.wide, self.high, x, y) = (wide, high, wide / 2, high / 2) }

    /// A side of the square, and where it begins.
    var side: Double { min(wide, high) / zoom }
    var left: Double { x - side / 2 }
    var top: Double { y - side / 2 }

    /// `right`, `down`: in sides of the square, where the part goes. `by`: how much closer.
    mutating func move(right: Double = 0, down: Double = 0, closer by: Double = 1) {
        x += right * side
        y += down * side
        zoom = min(max(zoom * by, 1), Self.closest)
        x = min(max(x, side / 2), wide - side / 2)
        y = min(max(y, side / 2), high - side / 2)
    }
}
