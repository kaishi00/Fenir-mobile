import Foundation

/// How the app gets to a server: at an address, or over a connection to the one that has a key.
enum Reach {
    private final class Open { weak var far: Far?; init(_ far: Far) { self.far = far } }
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
        return FarWay(far(to: link))
    }

    /// Everything that asks the same server shares one connection.
    private static func far(to link: AppLink) -> Far {
        lock.withLock {
            let name = link.place?.absoluteString ?? ""
            if let far = open[name]?.far { return far }
            open = open.filter { $0.value.far != nil }
            let far = Far(link: link, secret: own())
            open[name] = Open(far)
            return far
        }
    }

    /// The phone is on another network, or was asleep.
    static func moved() {
        let all = lock.withLock { open.values.compactMap(\.far) }
        Task { for far in all { await far.moved() } }
    }
}
