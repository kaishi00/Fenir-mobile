import Foundation

/// How the app gets to a server: at an address, or over a connection to the one that has a key.
enum Reach {
    private final class Open {
        /// The keyed way holds on to its connection, and whoever uses it to the way.
        weak var keyed: FarWay?
        weak var far: Far?
        weak var either: EitherWay?
        init(_ keyed: FarWay, _ far: Far) { (self.keyed, self.far) = (keyed, far) }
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

    /// For who is signed in: the owner's own address stands in where the keyed way doesn't get through.
    @Sendable static func way(to server: URL) -> any Way {
        guard let link = server.link, link.key != nil else { return AddressWay(server) }
        return lock.withLock {
            let (one, keyed) = opened(link)
            if let either = one.either { return either }
            let either = EitherWay(keyed) { learned(link)?.address.map(AddressWay.at) }
            one.either = either
            return either
        }
    }

    /// For who is about to say who they are: only who has the key answers, or whoever is at the address that they typed.
    @Sendable static func keyed(to server: URL) -> any Way {
        guard let link = server.link, link.key != nil else { return AddressWay(server) }
        return lock.withLock { opened(link).keyed }
    }

    /// Everything that asks the same server shares one connection, and what is known of it. It closes with the last of them.
    private static func opened(_ link: AppLink) -> (one: Open, keyed: FarWay) {
        let name = link.place?.absoluteString ?? ""
        if let one = open[name], let keyed = one.keyed { return (one, keyed) }
        open = open.filter { $0.value.keyed != nil }
        let far = Far(link: link, secret: own(), said: learned(link)), keyed = FarWay(far), one = Open(keyed, far)
        open[name] = one
        return (one, keyed)
    }

    // MARK: What it said of itself. It says nothing of who is signed in, and goes by the server's key.

    private static func kept(_ link: AppLink) -> String { "reached \(link.key ?? "")" }
    private static func learned(_ link: AppLink) -> Learned? { UserDefaults.standard.data(forKey: kept(link)).flatMap { try? JSONDecoder().decode(Learned.self, from: $0) } }

    static func learn(_ said: Wire.Away, of server: URL) {
        guard let link = server.link, let new = Learned(said, for: server), new != learned(link) else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: kept(link))
        let all = lock.withLock { open.values.compactMap(\.far) }
        Task { for far in all where await far.isFor(link.key) { await far.learn(new) } }
    }

    /// The phone is on another network, or was asleep.
    static func moved() {
        let all = lock.withLock { open.values.map { ($0.either, $0.keyed) } }
        Task { for (either, keyed) in all { if let either { await either.moved() } else { await keyed?.moved() } } }
    }
}
