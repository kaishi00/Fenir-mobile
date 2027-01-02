import Foundation

/// How the app gets to a server: at an address, or over a connection to the one that has a key.
enum Reach {
    private final class Open { weak var way: FarWay?; init(_ way: FarWay) { self.way = way } }
    private static let lock = NSLock()
    private nonisolated(unsafe) static var open: [String: Open] = [:]
    private static let name = "phone"

    /// This phone's own key. A server ties a sign-in to the first one that it came with, so it stays the same.
    private static func own() -> Data {
        if let kept = Kept.read(name) { return kept }
        let new = Far.newSecret()
        // If it can't be kept, the next start needs a new sign-in, as it does when the keychain keeps nothing.
        try? Kept.write(new, as: name)
        return new
    }

    @Sendable static func way(to server: URL) -> any Way {
        guard let link = server.link, link.key != nil else { return AddressWay(server) }
        // Everything that asks the same server shares one connection, and what is known of it.
        return lock.withLock {
            let name = link.place?.absoluteString ?? ""
            if let way = open[name]?.way { return way }
            open = open.filter { $0.value.way != nil }
            let way = FarWay(Far(link: link, secret: own()))
            open[name] = Open(way)
            return way
        }
    }

    /// The phone is on another network, or was asleep.
    static func moved() {
        let all = lock.withLock { open.values.compactMap(\.way) }
        Task { for way in all { await way.moved() } }
    }
}
