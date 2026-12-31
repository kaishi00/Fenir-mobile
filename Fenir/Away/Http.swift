import Foundation

/// A request and its answer as they go over a stream: plain HTTP/1.1, one of each.
enum Http {
    struct Answer: Equatable, Sendable {
        var status: Int
        var body: Data
    }

    static func request(_ method: String, _ path: String, body: Data?, secret: String?) -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nhost: fenir\r\nconnection: close\r\ncontent-length: \(body?.count ?? 0)\r\n"
        if let secret { head += "authorization: Bearer \(secret)\r\n" }
        return Data((head + "\r\n").utf8) + (body ?? Data())
    }

    /// All that came until the stream ended. Nothing if it isn't whole.
    static func answer(_ all: Data) -> Answer? {
        guard let cut = all.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: all[..<cut.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count > 1, let status = Int(first[1]) else { return nil }
        let headers = Dictionary(lines.dropFirst().compactMap { line -> (String, String)? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (line[..<colon].lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces).lowercased())
        }, uniquingKeysWith: { $1 })
        let rest = Data(all[cut.upperBound...])
        if headers["transfer-encoding"] == "chunked" { return pieces(rest).map { Answer(status: status, body: $0) } }
        if let length = headers["content-length"].flatMap({ Int($0) }) { return length < 0 || rest.count < length ? nil : Answer(status: status, body: Data(rest.prefix(length))) }
        return Answer(status: status, body: rest)
    }

    private static func pieces(_ all: Data) -> Data? {
        var rest = all[...], whole = Data()
        let end = Data("\r\n".utf8)
        while let line = rest.range(of: end) {
            guard let size = Int(String(decoding: rest[..<line.lowerBound], as: UTF8.self).split(separator: ";").first ?? "", radix: 16), size >= 0 else { return nil }
            if size == 0 { return whole }
            guard rest.distance(from: line.upperBound, to: rest.endIndex) - 2 >= size else { return nil }
            let stop = rest.index(line.upperBound, offsetBy: size)
            whole += rest[line.upperBound..<stop]
            rest = rest[rest.index(stop, offsetBy: 2)...]
        }
        return nil
    }
}
