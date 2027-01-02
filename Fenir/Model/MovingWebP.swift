import Foundation
import libwebp

/// Pictures that Fenir keeps small, one or many after each other. iOS reads WebP and can't write it.
enum WebP {
    /// Four bytes for each pixel, as many to a side.
    struct Square: Equatable, Sendable {
        var side: Int
        var rgba: [UInt8]
    }
    struct Frame: Sendable {
        var picture: Square
        /// How long it shows, in milliseconds.
        var ms: Double
    }

    /// One that stands still. `quality`: up to 100.
    static func still(_ picture: Square, quality: Float) -> Data? {
        var bytes: UnsafeMutablePointer<UInt8>?
        let side = Int32(picture.side), size = WebPEncodeRGBA(picture.rgba, side, side, side * 4, quality, &bytes)
        defer { WebPFree(bytes) }
        guard size > 0, let bytes else { return nil }
        return Data(bytes: bytes, count: size)
    }

    /// One that moves, again and again. Nil if it can't be written, or nobody waits for it any more.
    /// `far`: hears how far it is, from 0 to 1.
    static func moving(_ frames: [Frame], quality: Float, far: (Double) -> Void = { _ in }) -> Data? {
        guard let side = frames.first?.picture.side else { return nil }
        var how = WebPAnimEncoderOptions(), each = WebPConfig()
        guard WebPAnimEncoderOptionsInit(&how) != 0, WebPConfigInit(&each) != 0 else { return nil }
        each.quality = quality
        each.method = 3 // quicker, and hardly larger
        guard let encoder = WebPAnimEncoderNew(Int32(side), Int32(side), &how) else { return nil }
        defer { WebPAnimEncoderDelete(encoder) }
        var at = 0.0
        for (n, frame) in frames.enumerated() {
            if Task.isCancelled { return nil }
            var picture = WebPPicture()
            guard WebPPictureInit(&picture) != 0 else { return nil }
            defer { WebPPictureFree(&picture) }
            (picture.use_argb, picture.width, picture.height) = (1, Int32(side), Int32(side))
            guard WebPPictureImportRGBA(&picture, frame.picture.rgba, Int32(side * 4)) != 0, WebPAnimEncoderAdd(encoder, &picture, Int32(at), &each) != 0 else { return nil }
            at += max(1, frame.ms)
            far(Double(n + 1) / Double(frames.count))
        }
        // When the last one ends.
        guard WebPAnimEncoderAdd(encoder, nil, Int32(at), nil) != 0 else { return nil }
        var all = WebPData()
        WebPDataInit(&all)
        defer { WebPDataClear(&all) }
        guard WebPAnimEncoderAssemble(encoder, &all) != 0, let bytes = all.bytes else { return nil }
        return Data(bytes: bytes, count: all.size)
    }
}

/// What a bot's own picture is when it goes to Fenir: small, and without when or where it was taken. As `make` in its web app.
struct OwnPicture: Equatable, Sendable {
    /// Another one for each choice, and the same for each try, so that a second one changes nothing.
    var id: String
    var still: Data
    var moving: Data?
    /// "#rrggbb"
    var color: String

    init(id: String, still: Data, moving: Data?, color: String) { (self.id, self.still, self.moving, self.color) = (id, still, moving, color) }

    /// How wide and high it is made. The largest face is 84 points.
    static let side = 256
    /// How many a second are enough for a face, and how many there can be. All are in memory while it is made, 256 KB
    /// each, and iOS ends an app that takes much more. In a longer one they are further apart, so it can have any length.
    static let often = 15.0, mostAtOnce = 300
    /// From how many seconds on it moves less smoothly.
    static let smooth = Double(mostAtOnce) / often
    /// What Fenir takes, in bytes, since every device fetches it for every bot. What is larger is made smaller here, and never refused.
    static let largestMoving = 1 << 21

    /// Nil if it can't be made, or nobody waits for it any more.
    init?(_ frames: [WebP.Frame], id: String, largest: Int = Self.largestMoving, far: (Double) -> Void = { _ in }) {
        guard let first = frames.first?.picture, let still = WebP.still(first, quality: 86) else { return nil }
        (self.id, self.still, color) = (id, still, BotColor(strongestIn: first.smaller(32).rgba).hex)
        guard frames.count > 1 else { return }
        // Smaller before rougher. If not even the last will do, half as many of those, until they do.
        var tries: [(side: Int, often: Double, quality: Float)] = [(256, 15, 82), (256, 10, 70), (192, 10, 65), (160, 8, 50), (128, 6, 40)]
        let seconds = frames.reduce(0) { $0 + $1.ms } / 1000
        // And if what moves is so fine that it is gone in the smaller ones, the whole size with few parts.
        for side in [128, 256] {
            var less = min(6, Double(frames.count) / seconds) / (side == 256 ? 1 : 2)
            while less * seconds > 1 {
                tries.append((side, less, 40))
                less /= 2
            }
        }
        var fits = false
        for (n, how) in tries.enumerated() {
            let some = Self.fewer(frames, often: how.often).map { WebP.Frame(picture: $0.picture.smaller(how.side), ms: $0.ms) }
            let from = 1 - 1 / Double(n + 1), part = 1 / Double(n + 1) - 1 / Double(n + 2)
            guard let all = WebP.moving(some, quality: how.quality, far: { far(from + part * $0) }) else { return nil }
            guard all.count <= largest else { continue }
            fits = true
            let moves = all.dropFirst(30).prefix(4).elementsEqual("ANIM".utf8)
            if moves { moving = all }
            // With all there is, one that stands still has nothing in this part that moves.
            if moves || n == 0 { return }
        }
        // Nothing that one could see moves in any of them.
        if fits { return }
        return nil
    }

    /// What is left out adds its time to the one before, so that it takes as long as it did. Of those that come together, one
    /// that is different from what was shown before is kept, so that what moves doesn't stand still afterwards.
    static func fewer(_ all: [WebP.Frame], often: Double) -> [WebP.Frame] {
        let least = 1000 / often - 1
        var some: [WebP.Frame] = []
        for one in all {
            guard let last = some.last, last.ms < least else { some.append(one); continue }
            some[some.count - 1].ms += one.ms
            if some.count > 1, some[some.count - 2].picture == last.picture, one.picture != last.picture { some[some.count - 1].picture = one.picture }
        }
        return some
    }
}

extension WebP.Square {
    /// Each pixel is what was in its place, on average.
    func smaller(_ to: Int) -> WebP.Square {
        guard to < side else { return self }
        var small = [UInt8](repeating: 0, count: to * to * 4)
        for y in 0..<to {
            let rows = (y * side / to)..<max(y * side / to + 1, (y + 1) * side / to)
            for x in 0..<to {
                let columns = (x * side / to)..<max(x * side / to + 1, (x + 1) * side / to)
                var sum = (0, 0, 0, 0)
                for row in rows { for column in columns {
                    let at = (row * side + column) * 4, seen = Int(rgba[at + 3])
                    sum = (sum.0 + Int(rgba[at]) * seen, sum.1 + Int(rgba[at + 1]) * seen, sum.2 + Int(rgba[at + 2]) * seen, sum.3 + seen)
                } }
                let to = (y * to + x) * 4
                if sum.3 > 0 { (small[to], small[to + 1], small[to + 2]) = (UInt8(sum.0 / sum.3), UInt8(sum.1 / sum.3), UInt8(sum.2 / sum.3)) }
                small[to + 3] = UInt8(sum.3 / (rows.count * columns.count))
            }
        }
        return WebP.Square(side: to, rgba: small)
    }
}

extension BotColor {
    var hex: String { "#" + [red, green, blue].map { String(format: "%02x", Int((min(1, max(0, $0)) * 255).rounded())) }.joined() }
}
