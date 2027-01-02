import Foundation

/// A request and its answer as they go over a stream: plain HTTP/1.1, one of each.
enum Http {
    struct Broken: Error {}
    struct Answer: Equatable, Sendable {
        var status: Int
        var body: Data
    }

    static func request(_ method: String, _ path: String, headers: [String: String] = [:], body: Data? = nil) -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nhost: fenir\r\nconnection: close\r\ncontent-length: \(body?.count ?? 0)\r\n"
        // Whatever is in one, it stays one line.
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value.filter { !$0.isNewline })\r\n" }
        return Data((head + "\r\n").utf8) + (body ?? Data())
    }

    /// All that came until the stream ended. Nothing if it isn't whole.
    static func answer(_ all: Data) -> Answer? {
        var reader = Reader(), answer: Answer?
        guard let parts = try? reader.take(all), reader.canEnd else { return nil }
        for part in parts {
            switch part {
            case .began(let status, _): answer = Answer(status: status, body: Data())
            case .bytes(let data): answer?.body += data
            }
        }
        return answer
    }

    /// Reads an answer while it comes, in whatever parts.
    struct Reader {
        enum Part: Equatable { case began(status: Int, headers: [String: String]), bytes(Data) }
        private enum Next { case head, size, piece(Int), lineAfter, length(Int), rest, after, over }
        private var next = Next.head
        private var left = Data()

        /// Whether the answer is whole if nothing more comes.
        var canEnd: Bool {
            switch next {
            case .over, .rest: true
            default: false
            }
        }
        /// Whether it is whole already, whatever else comes.
        var isOver: Bool { if case .over = next { true } else { false } }

        mutating func take(_ more: Data) throws(Broken) -> [Part] {
            left += more
            var parts: [Part] = []
            while !left.isEmpty {
                switch next {
                case .head:
                    guard let end = left.range(of: Data("\r\n\r\n".utf8)) else { return parts }
                    let (status, headers) = try Self.head(left[..<end.lowerBound])
                    left = Data(left[end.upperBound...])
                    parts.append(.began(status: status, headers: headers))
                    if headers["transfer-encoding"]?.lowercased() == "chunked" { next = .size } else if let length = headers["content-length"] {
                        guard let size = Int(length), size >= 0 else { throw Broken() }
                        next = size == 0 ? .over : .length(size)
                    } else { next = .rest }
                case .size:
                    guard let line = left.range(of: Data("\r\n".utf8)) else { return parts }
                    guard let size = Int(String(decoding: left[..<line.lowerBound], as: UTF8.self).split(separator: ";").first ?? "", radix: 16), size >= 0 else { throw Broken() }
                    left = Data(left[line.upperBound...])
                    next = size == 0 ? .after : .piece(size)
                case .piece(let size), .length(let size):
                    let some = left.prefix(size), isPiece = if case .piece = next { true } else { false }
                    parts.append(.bytes(Data(some)))
                    left = Data(left.dropFirst(some.count))
                    if some.count < size { next = isPiece ? .piece(size - some.count) : .length(size - some.count) } else { next = isPiece ? .lineAfter : .over }
                case .lineAfter:
                    guard left.count >= 2 else { return parts }
                    guard left.prefix(2) == Data("\r\n".utf8) else { throw Broken() }
                    left = Data(left.dropFirst(2))
                    next = .size
                case .after: // more headers, which nobody needs, and an empty line
                    guard let line = left.range(of: Data("\r\n".utf8)) else { return parts }
                    if line.lowerBound == left.startIndex { next = .over }
                    left = Data(left[line.upperBound...])
                case .rest:
                    parts.append(.bytes(left))
                    left = Data()
                case .over: left = Data()
                }
            }
            return parts
        }

        private static func head(_ all: Data) throws(Broken) -> (Int, [String: String]) {
            let lines = String(decoding: all, as: UTF8.self).components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
            guard first.count > 1, first[0].hasPrefix("HTTP/1."), let status = Int(first[1]) else { throw Broken() }
            let headers = lines.dropFirst().compactMap { line -> (String, String)? in
                guard let colon = line.firstIndex(of: ":") else { return nil }
                return (line[..<colon].lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            }
            return (status, Dictionary(headers, uniquingKeysWith: { $1 }))
        }
    }
}
