import Foundation

/// What a bot writes, read as the parts that are drawn. Nothing in it is ever run or fetched, and what can't be read as
/// anything stands there as it was written. It reads the same as Fenir's web app does.
enum Written: Hashable, Sendable {
    /// Words that go on after each other: paragraphs, headings, lists and quotes.
    case lines([Line])
    /// `isOpen`: its end hasn't come yet.
    case code(kind: String, text: String, isOpen: Bool)
    case table(head: [[Span]], rows: [[[Span]]], sides: [Side])

    enum Side: Hashable, Sendable { case start, middle, end }

    struct Line: Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            case paragraph
            case heading(Int)
            /// Its number, or nil for a dot. What goes on in it after that is a paragraph.
            case item(String?)
            case done(Bool)
            case rule
        }
        var kind: Kind
        /// How deep in lists it stands.
        var depth = 0
        var isQuote = false
        var spans: [Span]
        var plain: String { spans.map(\.text).joined() }
    }

    struct Span: Hashable, Sendable {
        struct Look: OptionSet, Hashable, Sendable {
            let rawValue: Int
            static let strong = Look(rawValue: 1), slanted = Look(rawValue: 2), code = Look(rawValue: 4), struck = Look(rawValue: 8)
        }
        var text: String
        var look: Look = []
        var link: URL?
    }

    /// As it is read aloud, or stands in one line.
    var plain: String {
        switch self {
        case .lines(let lines): lines.map(\.plain).filter { !$0.isEmpty }.joined(separator: "\n")
        case .code(_, let text, _): text
        case .table(let head, let rows, _): ([head] + rows).map { $0.map { $0.map(\.text).joined() }.joined(separator: ", ") }.joined(separator: "\n")
        }
    }
    static func plain(_ text: String) -> String { read(text).map(\.plain).joined(separator: "\n") }

    /// No part with words gets much longer than this, so that while an answer comes in, only its end is set again.
    static let long = 1200

    static func read(_ text: String) -> [Written] {
        var reader = Reader()
        var all = reader.read(text.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        all = all.flatMap { part -> [Written] in
            guard case .lines(let lines) = part else { return [part] }
            var parts: [[Line]] = [[]], length = 0
            for line in lines {
                if length > long {
                    parts.append([])
                    length = 0
                }
                parts[parts.count - 1].append(line)
                length += line.spans.reduce(0) { $0 + $1.text.utf16.count }
            }
            return parts.filter { !$0.isEmpty }.map(Written.lines)
        }
        return all
    }
}

// MARK: Blocks

private struct Reader {
    private var all: [Written] = []

    private mutating func add(_ line: Written.Line) {
        if case .lines(let before) = all.last { all[all.count - 1] = .lines(before + [line]) } else { all.append(.lines([line])) }
    }

    mutating func read(_ lines: [String]) -> [Written] {
        draw(lines, depth: 0, quote: 0, first: nil)
        return all
    }

    /// `first`: what the first paragraph is, if it begins an item of a list.
    private mutating func draw(_ lines: [String], depth: Int, quote: Int, first: Written.Line.Kind?) {
        var i = 0, kind = first
        func line(_ kind: Written.Line.Kind, _ text: String) -> Written.Line { .init(kind: kind, depth: depth, isQuote: quote > 0, spans: Spans.read(text)) }
        while i < lines.count {
            let text = lines[i], bare = text.trimmingCharacters(in: .whitespaces)
            if bare.isEmpty {
                i += 1
                continue
            }
            if let fence = Self.fence(text) {
                if let of = kind { add(line(of, "")) }
                kind = nil
                let end = lines[(i + 1)...].firstIndex { Self.ends($0, fence.mark) }
                // A fence in a list is set in, and so is all in it.
                let inside = lines[(i + 1)..<(end ?? lines.count)].map { Self.without($0, spaces: fence.indent) }
                all.append(.code(kind: fence.kind, text: inside.joined(separator: "\n"), isOpen: end == nil))
                i = (end ?? lines.count) + 1
                continue
            }
            if let heading = Self.heading(text) {
                add(line(kind ?? .heading(heading.level), heading.text))
                kind = nil
                i += 1
                continue
            }
            if Self.isRule(bare) {
                add(.init(kind: .rule, depth: depth, isQuote: quote > 0, spans: []))
                i += 1
                continue
            }
            if bare.hasPrefix(">"), quote < 6 {
                var j = i
                while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).hasPrefix(">") { j += 1 }
                let inside = lines[i..<j].map { line -> String in
                    let rest = line.trimmingCharacters(in: .whitespaces).dropFirst()
                    return String(rest.hasPrefix(" ") ? rest.dropFirst() : rest)
                }
                draw(inside, depth: depth, quote: quote + 1, first: kind)
                kind = nil
                i = j
                continue
            }
            if let item = Self.item(text), depth < 6 {
                i = self.item(item, lines, i, depth, quote)
                continue
            }
            if text.contains("|"), i + 1 < lines.count, let sides = Self.sides(lines[i + 1]) {
                if let of = kind { add(line(of, "")) }
                kind = nil
                let head = Self.cells(text)
                var j = i + 2
                while j < lines.count, lines[j].contains("|") { j += 1 }
                let rows = lines[(i + 2)..<j].map { row in
                    let cells = Self.cells(row)
                    return head.indices.map { cells.indices.contains($0) ? Spans.read(cells[$0]) : [] }
                }
                all.append(.table(head: head.map { Spans.read($0) }, rows: rows, sides: head.indices.map { sides.indices.contains($0) ? sides[$0] : .start }))
                i = j
                continue
            }
            // A model that breaks a line means it, unlike a book that was typed on narrow pages.
            var j = i + 1
            while j < lines.count, !lines[j].trimmingCharacters(in: .whitespaces).isEmpty, Self.fence(lines[j]) == nil, Self.heading(lines[j]) == nil, Self.item(lines[j]) == nil, !Self.isRule(lines[j]),
                  !lines[j].trimmingCharacters(in: .whitespaces).hasPrefix(">"), !(lines[j].contains("|") && j + 1 < lines.count && Self.sides(lines[j + 1]) != nil) { j += 1 }
            add(line(kind ?? .paragraph, lines[i..<j].map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")))
            kind = nil
            i = j
        }
        // An item that has nothing in it yet.
        if let kind { add(line(kind, "")) }
    }

    /// One item with all that stands in it. Gives the line after it.
    private mutating func item(_ item: Item, _ lines: [String], _ at: Int, _ depth: Int, _ quote: Int) -> Int {
        var inside = [item.text], j = at + 1
        while j < lines.count {
            let line = lines[j], indent = line.prefix { $0 == " " || $0 == "\t" }.count, isEmpty = indent == line.count
            if !isEmpty {
                if indent <= item.indent + 1, Self.item(line) != nil || Self.isRule(line) { break }
                if indent <= item.indent, lines[j - 1].trimmingCharacters(in: .whitespaces).isEmpty || Self.fence(line) != nil || Self.heading(line) != nil { break }
            }
            inside.append(Self.without(line, spaces: item.indent + item.mark.count + 1))
            j += 1
        }
        var kind = Written.Line.Kind.item(item.number)
        for (mark, done) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where inside[0].hasPrefix(mark) {
            inside[0].removeFirst(mark.count)
            kind = .done(done)
        }
        draw(inside, depth: depth + 1, quote: quote, first: kind)
        return j
    }

    private struct Item { var indent: Int; var mark: String; var number: String?; var text: String }

    private static func item(_ line: String) -> Item? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.count, rest = line.dropFirst(indent)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let mark: Substring
        if digits.isEmpty { mark = rest.prefix(1) } else { mark = rest.prefix(digits.count + 1) }
        guard digits.isEmpty ? ["-", "*", "+", "•"].contains(mark) : digits.count < 10 && (mark.hasSuffix(".") || mark.hasSuffix(")")) else { return nil }
        let after = rest.dropFirst(mark.count)
        guard after.isEmpty && !digits.isEmpty || after.first == " " || after.first == "\t" else { return nil }
        if isRule(String(rest)) { return nil }
        return Item(indent: indent, mark: String(mark), number: digits.isEmpty ? nil : String(mark), text: after.trimmingCharacters(in: .whitespaces))
    }

    private static func fence(_ line: String) -> (mark: String, kind: String, indent: Int)? {
        let indent = line.prefix { $0 == " " }.count, rest = line.dropFirst(indent)
        guard let first = rest.first, first == "`" || first == "~" else { return nil }
        let mark = rest.prefix { $0 == first }, kind = rest.dropFirst(mark.count).trimmingCharacters(in: .whitespaces)
        guard mark.count >= 3, !kind.contains("`") else { return nil }
        return (String(mark), String(kind.prefix { !$0.isWhitespace }), indent)
    }
    private static func ends(_ line: String, _ mark: String) -> Bool {
        let bare = line.trimmingCharacters(in: .whitespaces)
        return bare.hasPrefix(mark) && bare.allSatisfy { $0 == mark.first }
    }
    private static func without(_ line: String, spaces: Int) -> String {
        String(line.dropFirst(min(spaces, line.prefix { $0 == " " || $0 == "\t" }.count)))
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let bare = line.trimmingCharacters(in: .whitespaces), level = bare.prefix { $0 == "#" }.count
        guard (1...6).contains(level), bare.dropFirst(level).first == " " else { return nil }
        var text = bare.dropFirst(level).trimmingCharacters(in: .whitespaces)
        if let end = text.lastIndex(of: " "), text[end...].dropFirst().allSatisfy({ $0 == "#" }), text[end...].count > 1 { text = text[..<end].trimmingCharacters(in: .whitespaces) }
        return (level, text)
    }

    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { !$0.isWhitespace }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    /// The line under the head of a table. Nil if it isn't one.
    private static func sides(_ line: String) -> [Written.Side]? {
        guard line.contains("-"), line.allSatisfy({ "|-: \t".contains($0) }) else { return nil }
        let all = cells(line)
        guard all.allSatisfy({ $0.contains("-") }), line.contains("|") else { return nil }
        return all.map { $0.hasSuffix(":") ? $0.hasPrefix(":") ? .middle : .end : .start }
    }

    private static func cells(_ line: String) -> [String] {
        var all: [String] = [""], isEscaped = false, inCode = false
        for c in line.trimmingCharacters(in: .whitespaces) {
            if isEscaped {
                all[all.count - 1] += c == "|" ? "|" : "\\\(c)"
                isEscaped = false
            } else if c == "\\" { isEscaped = true } else if c == "|", !inCode { all.append("") } else {
                if c == "`" { inCode.toggle() }
                all[all.count - 1].append(c)
            }
        }
        if isEscaped { all[all.count - 1] += "\\" }
        if all.count > 1, all[0].isEmpty { all.removeFirst() }
        if all.count > 1, all[all.count - 1].trimmingCharacters(in: .whitespaces).isEmpty { all.removeLast() }
        return all.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: Words

private struct Spans {
    private var all: [Written.Span] = []

    static func read(_ text: String) -> [Written.Span] {
        var spans = Spans()
        spans.read(Array(text)[...], [], nil, 0)
        return spans.all
    }

    private mutating func add(_ text: String, _ look: Written.Span.Look, _ link: URL?) {
        if text.isEmpty { return }
        if let last = all.last, last.look == look, last.link == link { all[all.count - 1].text += text } else { all.append(.init(text: text, look: look, link: link)) }
    }

    private mutating func read(_ text: ArraySlice<Character>, _ look: Written.Span.Look, _ link: URL?, _ depth: Int) {
        var i = text.startIndex, plain = ""
        /// Marks that have no end from here on, so that nobody looks for it again at each of them.
        var endless: Set<String> = []
        func at(_ j: Int) -> Character? { text.indices.contains(j) ? text[j] : nil }
        func has(_ mark: String, _ j: Int) -> Bool {
            var j = j
            for c in mark {
                if at(j) != c { return false }
                j += 1
            }
            return true
        }
        func isWord(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }
        func find(_ mark: String, from: Int) -> Int? {
            if endless.contains(mark) || from >= text.endIndex { return nil }
            var j = from
            while j < text.endIndex {
                if has(mark, j) { return j }
                j += 1
            }
            endless.insert(mark)
            return nil
        }

        while i < text.endIndex {
            let c = text[i]
            // A formula stays as it was written, or its signs would be taken for others.
            if let formula = [("$$", "$$"), ("\\(", "\\)"), ("\\[", "\\]")].first(where: { has($0.0, i) }), let end = find(formula.1, from: i + 2), end > i + 2 {
                add(plain, look, link)
                plain = ""
                add(String(text[(i + 2)..<end]).trimmingCharacters(in: .whitespacesAndNewlines), look.union(.code), link)
                i = end + 2
                continue
            }
            if c == "\\", let next = at(i + 1), "\\`*_{}[]()#+-.!~|>$".contains(next) {
                plain.append(next)
                i += 2
                continue
            }
            if c == "`" {
                let count = text[i...].prefix { $0 == "`" }.count, mark = String(repeating: "`", count: count)
                var end = find(mark, from: i + count)
                // One with more of them is another mark.
                while let here = end, at(here + count) == "`" {
                    let more = text[here...].prefix { $0 == "`" }.count
                    end = here + more < text.endIndex ? find(mark, from: here + more) : nil
                }
                if let end {
                    add(plain, look, link)
                plain = ""
                    var code = String(text[(i + count)..<end])
                    if code.count > 2, code.hasPrefix(" "), code.hasSuffix(" ") { code = String(code.dropFirst().dropLast()) }
                    add(code, look.union(.code), link)
                    i = end + count
                } else {
                    plain += mark
                    i += count
                }
                continue
            }
            if link == nil, c == "[" || c == "!" && at(i + 1) == "[", let found = Self.link(text, c == "!" ? i + 1 : i) {
                add(plain, look, link)
                plain = ""
                let words = found.label.isEmpty ? Array(found.address)[...] : found.label
                // A picture is a link to it, since nothing is fetched by itself.
                if let to = Self.safe(found.address) { read(words, look, to, depth + 1) } else { read(words, look, nil, depth + 1) }
                i = found.end
                continue
            }
            if depth < 6, "*_~".contains(c), let found = mark(i) {
                add(plain, look, link)
                plain = ""
                read(text[found.from..<found.to], look.union(found.look), link, depth + 1)
                i = found.next
                continue
            }
            if link == nil, c == "h", has("http://", i) || has("https://", i), !isWord(at(i - 1)) {
                let address = Self.address(text[i...])
                if let to = Self.safe(address) {
                    add(plain, look, link)
                plain = ""
                    add(address, look, to)
                    i += address.count
                    continue
                }
            }
            plain.append(c)
            i += 1
        }
        add(plain, look, link)

        func mark(_ i: Int) -> (from: Int, to: Int, next: Int, look: Written.Span.Look)? {
            let c = text[i], isDouble = at(i + 1) == c
            if c == "~", !isDouble { return nil }
            let mark = String(repeating: c, count: isDouble ? 2 : 1), from = i + mark.count
            guard let first = at(from), !first.isWhitespace, first != c || isDouble && c == "*" else { return nil }
            // In a word it is part of a name.
            if c == "_", isWord(at(i - 1)) { return nil }
            var end = find(mark, from: from + 1)
            while let here = end {
                let isEnd = !(at(here - 1)?.isWhitespace ?? true) && (isDouble ? at(here + 2) != c || c != "*" : at(here + 1) != c && at(here - 1) != c) && !(c == "_" && isWord(at(here + mark.count)))
                if isEnd { break }
                end = find(mark, from: here + (!isDouble && at(here + 1) == c ? 2 : 1))
            }
            return end.map { (from, $0, $0 + mark.count, c == "~" ? .struck : isDouble ? .strong : .slanted) }
        }
    }

    private static func link(_ text: ArraySlice<Character>, _ at: Int) -> (label: ArraySlice<Character>, address: String, end: Int)? {
        var j = at + 1, deep = 0
        while j < text.endIndex, j - at < 2000 {
            if text[j] == "\\" { j += 2; continue }
            if text[j] == "[" { deep += 1 }
            if text[j] == "]" {
                if deep == 0 { break }
                deep -= 1
            }
            j += 1
        }
        guard j + 1 < text.endIndex, text[j] == "]", text[j + 1] == "(" else { return nil }
        let label = text[(at + 1)..<j]
        var k = j + 2, open = 0
        while k < text.endIndex, text[k] != "\n", k - j < 2000 {
            if text[k] == "(" { open += 1 }
            if text[k] == ")" {
                if open == 0 { break }
                open -= 1
            }
            k += 1
        }
        guard k < text.endIndex, text[k] == ")" else { return nil }
        // What follows a space is its title.
        let address = String(text[(j + 2)..<k]).trimmingCharacters(in: .whitespaces).prefix { !$0.isWhitespace }
        return (label, address.trimmingCharacters(in: CharacterSet(charactersIn: "<>")), k + 1)
    }

    /// Ends before what belongs to the sentence around it. Chinese and Japanese have no space there.
    private static func address(_ text: ArraySlice<Character>) -> String {
        var all = Array(text.prefix { !$0.isWhitespace && !"<>\"'`。，、；：！？（）「」『』【】〔〕《》*".contains($0) })
        while let last = all.last {
            if ".,;:!?_~]".contains(last) || last == ")" && all.count(where: { $0 == ")" }) > all.count(where: { $0 == "(" }) { all.removeLast() } else { break }
        }
        return String(all)
    }

    /// Only what opens a page or a mail.
    private static func safe(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return scheme == "mailto" || url.host() != nil ? url : nil
    }
}
