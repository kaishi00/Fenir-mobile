import Foundation

/// How the app gets to a server: at an address, or over a connection to the one that has a key.
enum Reach {
    private final class Open {
        weak var way: EitherWay?
        let far: Far
        init(_ way: EitherWay, _ far: Far) { (self.way, self.far) = (way, far) }
    }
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
            let said = learned(link), far = Far(link: link, secret: own(), said: said)
            let way = EitherWay(FarWay(far)) { learned(link)?.address.map(AddressWay.at) }
            open[name] = Open(way, far)
            return way
        }
    }

    // MARK: What it said of itself. It says nothing of who is signed in, and goes by the server's key.

    private static func kept(_ link: AppLink) -> String { "reached \(link.key ?? "")" }
    private static func learned(_ link: AppLink) -> Learned? { UserDefaults.standard.data(forKey: kept(link)).flatMap { try? JSONDecoder().decode(Learned.self, from: $0) } }

    static func learn(_ said: Wire.Away, of server: URL) {
        guard let link = server.link, let new = Learned(said, for: server), new != learned(link) else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: kept(link))
        let all = lock.withLock { open.values.filter { $0.way != nil }.map(\.far) }
        Task { for far in all where await far.isFor(link.key) { await far.learn(new) } }
    }

    /// The phone is on another network, or was asleep.
    static func moved() {
        let all = lock.withLock { open.values.compactMap(\.way) }
        Task { for way in all { await way.moved() } }
    }
}
