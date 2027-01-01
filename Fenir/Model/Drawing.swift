import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A drawn face that bots can start with. Each is 200 wide and high, has a color for its bot, and parts that move.
///
/// `faces.json` is made from Fenir's `packages/web/src/faces/drawn.ts` by `scripts/faces.mjs`, so the faces only change
/// there. Their parts are SVG, of which this reads just what they use.
struct Drawing: Identifiable, Equatable, Sendable {
    let id: String
    /// In English. What a screen shows of it is translated there.
    let name: String
    let color: BotColor
    let parts: [Part]

    struct Part: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case shape(Shape), group([Part]) }
        var kind: Kind
        /// What it is: "head", "eyes", "smoke". See `Pose`.
        var classes: Set<String> = []
        var opacity = 1.0

        private var ends: [CGPoint] {
            switch kind {
            case .shape(let shape): shape.outline.compactMap(\.end)
            case .group(let parts): parts.flatMap(\.ends)
            }
        }
        /// What a part that grows turns about.
        var middle: CGPoint? {
            let all = ends, x = all.map(\.x), y = all.map(\.y)
            guard let left = x.min(), let right = x.max(), let top = y.min(), let bottom = y.max() else { return nil }
            return CGPoint(x: (left + right) / 2, y: (top + bottom) / 2)
        }
    }

    struct Shape: Equatable, Sendable {
        var outline: [Line]
        var fill: BotColor?
        var stroke: BotColor?
        var width = 1.0
        var roundEnds = false
    }

    enum Line: Equatable, Sendable {
        case move(CGPoint), line(CGPoint), curve(CGPoint, CGPoint, CGPoint), close

        var end: CGPoint? {
            switch self {
            case .move(let p), .line(let p), .curve(_, _, let p): p
            case .close: nil
            }
        }
    }

    /// All of them, in the order in which they are offered.
    static let all: [Drawing] = {
        guard let file = Bundle.main.url(forResource: "faces", withExtension: "json"), let data = try? Data(contentsOf: file) else { return [] }
        return read(data)
    }()
    static func named(_ id: String) -> Drawing? { all.first { $0.id == id } }

    static func read(_ data: Data) -> [Drawing] {
        struct Written: Decodable { var id, name, color, parts: String }
        return ((try? JSONDecoder().decode([Written].self, from: data)) ?? []).compactMap { written in
            guard let color = BotColor(hex: written.color), let parts = SVG.parts(of: written.parts) else { return nil }
            return Drawing(id: written.id, name: written.name, color: color, parts: parts)
        }
    }
}

extension BotColor {
    /// "#fff" or "#a9b6ff".
    init?(hex: String) {
        guard hex.hasPrefix("#") else { return nil }
        var digits = String(hex.dropFirst())
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, let all = Int(digits, radix: 16) else { return nil }
        self.init(red: Double(all >> 16) / 255, green: Double(all >> 8 & 255) / 255, blue: Double(all & 255) / 255)
    }
}

/// Reads the SVG of a drawing. Something it doesn't know makes all of it unread, which a test notices.
private final class SVG: NSObject, XMLParserDelegate {
    private struct Open { var part: Drawing.Part, given: [String: String] }
    private var open = [Open(part: .init(kind: .group([])), given: [:])]
    private var isWrong = false

    static func parts(of text: String) -> [Drawing.Part]? {
        let reader = SVG(), parser = XMLParser(data: Data("<svg>\(text)</svg>".utf8))
        parser.delegate = reader
        guard parser.parse(), !reader.isWrong, case .group(let parts) = reader.open[0].part.kind, case .group(let all)? = parts.first?.kind else { return nil }
        return all
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes own: [String: String] = [:]) {
        // A shape takes its colors and lines from the group around it, if it has none of its own.
        let passedOn = ["fill", "stroke", "stroke-width", "stroke-linecap"]
        let given = open.last!.given.merging(own.filter { passedOn.contains($0.key) }) { $1 }
        let classes = Set((own["class"] ?? "").split(separator: " ").map(String.init)), opacity = own["opacity"].flatMap(Double.init) ?? 1
        func n(_ key: String) -> Double { own[key].flatMap(Double.init) ?? 0 }
        var outline: [Drawing.Line]?
        switch name {
        case "svg", "g": break
        case "path":
            var path = PathReader(own["d"] ?? "")
            outline = path.lines()
        case "circle": outline = Self.oval(n("cx"), n("cy"), n("r"), n("r"))
        case "ellipse": outline = Self.oval(n("cx"), n("cy"), n("rx"), n("ry"))
        case "rect": outline = Self.rectangle(n("x"), n("y"), n("width"), n("height"), n("rx"))
        default: isWrong = true
        }
        if name != "svg", name != "g", outline == nil { isWrong = true }
        func color(_ key: String, otherwise: String) -> BotColor? {
            let text = given[key] ?? otherwise
            if text == "none" { return nil }
            let color = BotColor(hex: text)
            if color == nil { isWrong = true }
            return color
        }
        let kind: Drawing.Part.Kind = outline.map {
            .shape(.init(outline: $0, fill: color("fill", otherwise: "#000"), stroke: color("stroke", otherwise: "none"),
                         width: given["stroke-width"].flatMap(Double.init) ?? 1, roundEnds: given["stroke-linecap"] == "round"))
        } ?? .group([])
        open.append(Open(part: .init(kind: kind, classes: classes, opacity: opacity), given: given))
    }

    func parser(_ parser: XMLParser, didEndElement: String, namespaceURI: String?, qualifiedName: String?) {
        let done = open.removeLast().part
        guard case .group(let parts) = open[open.count - 1].part.kind else { isWrong = true; return }
        open[open.count - 1].part.kind = .group(parts + [done])
    }

    private static func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> [Drawing.Line] {
        [.move(CGPoint(x: x + rx, y: y))] + PathReader.arc(from: CGPoint(x: x + rx, y: y), to: CGPoint(x: x - rx, y: y), rx, ry, isLarge: false, isClockwise: true)
            + PathReader.arc(from: CGPoint(x: x - rx, y: y), to: CGPoint(x: x + rx, y: y), rx, ry, isLarge: false, isClockwise: true) + [.close]
    }

    private static func rectangle(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ rx: Double) -> [Drawing.Line] {
        let r = min(rx, width / 2, height / 2), right = x + width, bottom = y + height
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        guard r > 0 else { return [.move(p(x, y)), .line(p(right, y)), .line(p(right, bottom)), .line(p(x, bottom)), .close] }
        func corner(_ a: CGPoint, _ b: CGPoint) -> [Drawing.Line] { [.line(a)] + PathReader.arc(from: a, to: b, r, r, isLarge: false, isClockwise: true) }
        return [.move(p(x + r, y))] + corner(p(right - r, y), p(right, y + r)) + corner(p(right, bottom - r), p(right - r, bottom))
            + corner(p(x + r, bottom), p(x, bottom - r)) + corner(p(x, y + r), p(x + r, y)) + [.close]
    }
}

/// The `d` of an SVG path.
private struct PathReader {
    private let text: [Character]
    private var at = 0

    init(_ text: String) { self.text = Array(text) }

    private mutating func skip() { while at < text.count, text[at] == " " || text[at] == "," || text[at] == "\n" { at += 1 } }
    private mutating func number() -> Double? {
        skip()
        let start = at
        var hasPoint = false
        if at < text.count, text[at] == "-" { at += 1 }
        while at < text.count, text[at].isNumber || (text[at] == "." && !hasPoint) { hasPoint = hasPoint || text[at] == "."; at += 1 }
        return Double(String(text[start..<at]))
    }
    /// The two switches of an arc are one digit each, also with nothing between them and what follows.
    private mutating func digit() -> Bool? {
        skip()
        guard at < text.count, text[at] == "0" || text[at] == "1" else { return nil }
        at += 1
        return text[at - 1] == "1"
    }

    /// Nil if there is something in it that this doesn't know.
    mutating func lines() -> [Drawing.Line]? {
        var all: [Drawing.Line] = [], now = CGPoint.zero, start = CGPoint.zero, pull: CGPoint?, command: Character = " "
        while true {
            skip()
            guard at < text.count else { return all }
            if text[at].isLetter { command = text[at]; at += 1 } else if command == "M" { command = "L" } else if command == "m" { command = "l" } else if command.lowercased() == "z" || command == " " { return nil }
            let isRelative = command.isLowercase, from = now
            func point(_ x: Double, _ y: Double) -> CGPoint { isRelative ? CGPoint(x: from.x + x, y: from.y + y) : CGPoint(x: x, y: y) }
            var nextPull: CGPoint?
            switch command.lowercased() {
            case "z":
                all.append(.close)
                now = start
            case "m", "l":
                guard let x = number(), let y = number() else { return nil }
                now = point(x, y)
                if command.lowercased() == "m" { start = now; all.append(.move(now)) } else { all.append(.line(now)) }
            case "h":
                guard let x = number() else { return nil }
                now.x = isRelative ? now.x + x : x
                all.append(.line(now))
            case "v":
                guard let y = number() else { return nil }
                now.y = isRelative ? now.y + y : y
                all.append(.line(now))
            case "c", "s":
                var first = pull.map { CGPoint(x: 2 * from.x - $0.x, y: 2 * from.y - $0.y) } ?? from
                if command.lowercased() == "c" {
                    guard let x = number(), let y = number() else { return nil }
                    first = point(x, y)
                }
                guard let x2 = number(), let y2 = number(), let x = number(), let y = number() else { return nil }
                now = point(x, y)
                nextPull = point(x2, y2)
                all.append(.curve(first, point(x2, y2), now))
            case "q":
                guard let x1 = number(), let y1 = number(), let x = number(), let y = number() else { return nil }
                let middle = point(x1, y1)
                now = point(x, y)
                func toward(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + (middle.x - p.x) * 2 / 3, y: p.y + (middle.y - p.y) * 2 / 3) }
                all.append(.curve(toward(from), toward(now), now))
            case "a":
                guard let rx = number(), let ry = number(), number() == 0, let isLarge = digit(), let isClockwise = digit(), let x = number(), let y = number() else { return nil }
                now = point(x, y)
                all += Self.arc(from: from, to: now, rx, ry, isLarge: isLarge, isClockwise: isClockwise)
            default: return nil
            }
            pull = nextPull
        }
    }

    /// As curves, each at most a quarter of the way around.
    static func arc(from a: CGPoint, to b: CGPoint, _ rx: Double, _ ry: Double, isLarge: Bool, isClockwise: Bool) -> [Drawing.Line] {
        guard rx > 0, ry > 0, a != b else { return [.line(b)] }
        // On a circle with a radius of 1, where the middle lies beside the line between both.
        let half = (x: (b.x - a.x) / 2 / rx, y: (b.y - a.y) / 2 / ry), length = max(1, (half.x * half.x + half.y * half.y).squareRoot())
        let (wide, high) = (rx * length, ry * length), h = (x: half.x / length, y: half.y / length), squared = h.x * h.x + h.y * h.y
        let away = max(0, 1 / squared - 1).squareRoot() * (isLarge == isClockwise ? 1 : -1)
        let middle = (x: (a.x + b.x) / 2 / wide + away * h.y, y: (a.y + b.y) / 2 / high - away * h.x)
        let begin = atan2(a.y / high - middle.y, a.x / wide - middle.x)
        var turn = atan2(b.y / high - middle.y, b.x / wide - middle.x) - begin
        if isClockwise, turn <= 0 { turn += 2 * .pi } else if !isClockwise, turn >= 0 { turn -= 2 * .pi }
        let count = Int((abs(turn) / (.pi / 2) - 1e-9).rounded(.up)), step = turn / Double(count), pull = 4 / 3 * tan(step / 4)
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: (middle.x + x) * wide, y: (middle.y + y) * high) }
        return (0..<count).map { i in
            let one = begin + step * Double(i), two = one + step
            return .curve(at(cos(one) - pull * sin(one), sin(one) + pull * cos(one)), at(cos(two) + pull * sin(two), sin(two) - pull * cos(two)), i == count - 1 ? b : at(cos(two), sin(two)))
        }
    }
}
