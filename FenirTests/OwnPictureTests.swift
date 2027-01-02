import Foundation
import Testing
@testable import Fenir

/// The picture that a person gives a bot, as it is made for Fenir.
struct OwnPictureTests {
    /// Noise, which nothing makes small, with more red each time.
    private func frames(_ count: Int, ms: Double, side: Int = OwnPicture.side) -> [WebP.Frame] {
        var n = UInt32(7)
        return (0..<count).map { at in
            WebP.Frame(picture: WebP.Square(side: side, rgba: (0..<side * side).flatMap { _ -> [UInt8] in
                n = n &* 1_664_525 &+ 1_013_904_223
                return [200, UInt8(n >> 24) / 2, UInt8(truncatingIfNeeded: at), 255]
            }), ms: ms)
        }
    }
    private func letters(_ data: Data?, _ from: Int, _ to: Int) -> String { String(decoding: (data ?? Data()).dropFirst(from).prefix(to - from), as: UTF8.self) }

    /// The server looks at the same letters.
    @Test func itIsWhatFenirTakes() throws {
        let one = try #require(OwnPicture(frames(1, ms: 0), id: "a"))
        #expect(letters(one.still, 0, 4) == "RIFF" && letters(one.still, 8, 12) == "WEBP" && letters(one.still, 30, 34) != "ANIM" && one.moving == nil)
        #expect(one.still.count < 1 << 19 && one.color.wholeMatch(of: /#[0-9a-f]{6}/) != nil)
        let some = try #require(OwnPicture(frames(4, ms: 100), id: "a"))
        #expect(letters(some.moving, 0, 4) == "RIFF" && letters(some.moving, 30, 34) == "ANIM")
    }

    /// Whatever it is, it is made to fit. Nobody is refused.
    @Test func whatIsTooLargeIsMadeSmaller() throws {
        var far: [Double] = []
        let all = frames(20, ms: 100), whole = try #require(OwnPicture(all, id: "a")?.moving), small = try #require(OwnPicture(all, id: "a", largest: whole.count / 40) { far.append($0) }?.moving)
        #expect(small.count <= whole.count / 40)
        #expect(far == far.sorted() && far.allSatisfy { (0...1).contains($0) })
    }

    @Test func whatIsLeftOutKeepsItsTime() {
        let some = OwnPicture.fewer(frames(30, ms: 1000 / 30, side: 1), often: 10)
        #expect(some.count == 10 && abs(some.reduce(0) { $0 + $1.ms } - 1000) < 0.01)
    }

    /// What nobody sees doesn't color what is beside it.
    @Test func aSmallerOneIsTheAverage() {
        let small = WebP.Square(side: 2, rgba: [200, 0, 0, 255, 100, 0, 0, 255, 0, 255, 0, 0, 0, 0, 255, 0]).smaller(1)
        #expect(small.rgba == [150, 0, 0, 127])
    }
}
