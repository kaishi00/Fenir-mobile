import Foundation
import Testing
@testable import Fenir

struct DrawingTests {
    private func one(_ parts: String) -> Drawing? {
        let json = try? JSONEncoder().encode([["id": "x", "name": "X", "color": "#a9b6ff", "parts": parts]])
        return json.flatMap { Drawing.read($0).first }
    }
    private func outline(_ path: String) -> [Drawing.Line]? {
        guard case .shape(let shape)? = one("<path d=\"\(path)\"/>")?.parts.first?.kind else { return nil }
        return shape.outline
    }

    @Test func allOfTheFileIsRead() {
        #expect(Set(Drawing.all.map(\.id)).count == 16)
        for drawing in Drawing.all { #expect(drawing.parts.count > 2 && drawing.color.takesDarkWords, "\(drawing.id)") }
    }

    @Test func whatItDoesNotKnowIsNotDrawnWrongly() {
        #expect(one("<path d=\"M0 0h9\"/>") != nil)
        for parts in ["<text>Hi</text>", "<path d=\"M0 0t4 4\"/>", "<path d=\"M0 0h\"/>", "<path d=\"M0 0h9Z1\"/>", "<circle r=\"4\" fill=\"red\"/>", "<path d=\"M0 0h9\"/><g>"] { #expect(one(parts) == nil, "\(parts)") }
    }

    @Test func numbersMayTouch() {
        #expect(outline("M1 2l.5.5-1-1h3V9z") == [.move(CGPoint(x: 1, y: 2)), .line(CGPoint(x: 1.5, y: 2.5)), .line(CGPoint(x: 0.5, y: 1.5)), .line(CGPoint(x: 3.5, y: 1.5)), .line(CGPoint(x: 3.5, y: 9)), .close])
        // Both switches of an arc and the number after them.
        #expect(outline("M0 0a5 5 0 0110 0")?.last?.end == CGPoint(x: 10, y: 0))
    }

    @Test func aGroupGivesItsColorsToWhatHasNone() throws {
        guard case .group(let parts)? = one("<g fill=\"none\" stroke=\"#fff\"><path d=\"M0 0h9\"/><path fill=\"#000\" d=\"M0 0h9\"/></g>")?.parts.first?.kind,
              case .shape(let line) = parts[0].kind, case .shape(let both) = parts[1].kind else { Issue.record("not read"); return }
        #expect(line.fill == nil && line.stroke == BotColor(red: 1, green: 1, blue: 1))
        #expect(both.fill == BotColor(red: 0, green: 0, blue: 0) && both.stroke != nil)
    }

    @Test func aBotAsleepHasItsEyesClosedAndItsLightsOff() {
        for (part, sleeps, awake) in [("eyes", false, true), ("on", false, true), ("shut", true, false), ("off", true, false), ("bloom", false, false), ("head", true, true)] {
            #expect((Pose([part], .sleeps, at: 1) != nil) == sleeps && (Pose([part], .awake, at: nil) != nil) == awake, "\(part)")
        }
        #expect(Pose(["bloom"], .needsYou, at: nil) != nil && Pose(["bud"], .needsYou, at: nil) == nil)
    }

    @Test func eyesCloseWhereTheyAre() throws {
        let eyes = try #require(one("<g class=\"eyes\"><circle cx=\"82\" cy=\"84\" r=\"8\"/><circle cx=\"118\" cy=\"84\" r=\"8\"/></g>")?.parts.first)
        #expect(Pose(eyes.classes, .awake, at: 1)?.about == nil)
        let middle = try #require(eyes.middle)
        #expect(abs(middle.x - 100) < 0.01 && abs(middle.y - 84) < 0.01)
    }

    @Test func nothingMovesWithoutATimeOrAsleep() {
        #expect(Pose(["smoke"], .works, at: nil) == Pose(["sea"], .works, at: nil))
        #expect(Pose(["head"], .sleeps, at: 1) == Pose(["head"], .sleeps, at: 2))
        #expect(Pose(["head"], .thinks, at: 1) != Pose(["head"], .thinks, at: 2))
    }

    /// Nothing leaps from one picture to the next, but for what starts over where it can't be seen.
    @Test func partsMoveSmoothly() throws {
        for mood in [Pose.Mood.thinks, .works, .needsYou] {
            for part in ["head", "eyes", "call", "beat", "sea", "twinkle", "glow", "bubbles", "smoke", "light", "waves", "flame", "tail", "arm"] {
                var before = try #require(Pose([part], mood, at: 0))
                for step in 1...600 {
                    let now = try #require(Pose([part], mood, at: Double(step) / 60))
                    #expect(abs(now.x - before.x) < 1.5 && abs(now.y - before.y) < 1.5 && abs(now.turn - before.turn) < 2.5 && abs(now.wide - before.wide) < 0.05 && abs(now.opacity - before.opacity) < 0.1, "\(part) at \(step)")
                    before = now
                }
            }
        }
    }
}
