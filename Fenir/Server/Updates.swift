import Foundation

/// Takes the updates out of the body of GET /v1/updates, however it is cut into pieces.
struct UpdateReader {
    struct One: Equatable, Sendable {
        /// What to ask for next time as `after`.
        var place: String?
        var update: Wire.Update
    }
    private var rest = Data()

    mutating func read(_ piece: Data) -> [One] {
        rest.append(piece)
        var found: [One] = []
        while let end = rest.firstRange(of: Data("\n\n".utf8)) {
            let block = rest[rest.startIndex..<end.lowerBound]
            if let one = Self.parse(block) { found.append(one) }
            rest = Data(rest[end.upperBound...])
        }
        return found
    }

    private static func parse(_ block: Data) -> One? {
        func field(_ name: String) -> Data? {
            let start = Data("\(name): ".utf8)
            return block.split(separator: UInt8(ascii: "\n")).first { $0.starts(with: start) }.map { Data($0.dropFirst(start.count)) }
        }
        guard let data = field("data") else { return nil } // a comment, which only keeps the connection open
        let place = field("id").map { String(decoding: $0, as: UTF8.self) }
        do { return One(place: place, update: try JSONDecoder().decode(Wire.Update.self, from: data)) } catch is Wire.Update.Unfamiliar {
            return nil
        } catch {
            // It said something that this app should know and can't read. Whatever it was, loading again brings it.
            return One(place: place, update: .farBehind(gone: [], bots: []))
        }
    }
}
