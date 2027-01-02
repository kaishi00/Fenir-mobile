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
        // The same one again and again doesn't move.
        #expect(try #require(OwnPicture(Array(repeating: frames(1, ms: 100)[0], count: 4), id: "a")).moving == nil)
    }

    /// Whatever it is, it is made to fit. Nobody is refused.
    @Test func whatIsTooLargeIsMadeSmaller() throws {
        var far: [Double] = []
        let all = frames(8, ms: 250), whole = try #require(OwnPicture(all, id: "a")?.moving), small = try #require(OwnPicture(all, id: "a", largest: whole.count / 40) { far.append($0) }?.moving)
        #expect(small.count <= whole.count / 40)
        #expect(far == far.sorted() && far.allSatisfy { (0...1).contains($0) })
    }

    @Test func whatIsLeftOutKeepsItsTime() {
        let some = OwnPicture.fewer(frames(30, ms: 1000 / 30, side: 1), often: 10)
        #expect(some.count == 10 && abs(some.reduce(0) { $0 + $1.ms } - 1000) < 0.01)
    }

    /// Every second one is the same, and exactly those would be left.
    @Test func whatMovesStillMovesWithFewer() {
        let two = frames(2, ms: 100, side: 2), some = OwnPicture.fewer((0..<20).map { two[$0 % 2] }, often: 5)
        #expect(some.count == 10 && some.contains { $0.picture != some[0].picture })
    }

    /// A fine pattern that changes places is the same gray in a smaller one. It doesn't stand still because of that.
    @Test func whatIsFineStillMoves() throws {
        let side = OwnPicture.side, two = [0, 1].map { odd in
            WebP.Frame(picture: WebP.Square(side: side, rgba: (0..<side * side).flatMap { at -> [UInt8] in (at / side + at) % 2 == odd ? [255, 255, 255, 255] : [0, 0, 0, 255] }), ms: 100)
        }
        let all = (0..<12).map { two[$0 % 2] }, whole = try #require(OwnPicture(all, id: "a")?.moving)
        #expect(try #require(OwnPicture(all, id: "a", largest: whole.count * 2 / 3)).moving != nil)
    }

    /// What nobody sees doesn't color what is beside it.
    @Test func aSmallerOneIsTheAverage() {
        let small = WebP.Square(side: 2, rgba: [200, 0, 0, 255, 100, 0, 0, 255, 0, 255, 0, 0, 0, 0, 255, 0]).smaller(1)
        #expect(small.rgba == [150, 0, 0, 127])
    }

    /// Never beyond the picture, so that no edge of it gets into a face.
    @Test func thePartStaysInThePicture() {
        var part = PicturePart(wide: 400, high: 300)
        #expect(part.left == 50 && part.top == 0 && part.side == 300)
        part.move(right: 5, down: 5)
        #expect(part.left == 100 && part.top == 0)
        part.move(closer: 2)
        #expect(part.side == 150 && part.left == 175 && part.top == 75) // around the same middle
        part.move(right: -9, down: 9, closer: 100)
        #expect(part.zoom == PicturePart.closest && part.left >= 0 && part.top + part.side <= 300)
        part.move(closer: 0)
        #expect(part.side == 300 && part.left >= 0 && part.left <= 100 && part.top == 0)
    }
}
