import Foundation

/// A Fenir that says on the network at home that it is there. Anyone in that network can say so, and the name is only what
/// its computer calls itself. Who it really is shows with the key, once the app connects.
struct Nearby: Hashable, Identifiable, Sendable {
    let key: String
    let name: String
    /// Nobody has set it up yet.
    let isFresh: Bool
    /// What it is announced as, which its address is asked with.
    let service: String
    var id: String { key }

    init?(service: String, _ said: [String: String]) {
        guard let key = said["key"], key.wholeMatch(of: /[0-9a-f]{64}/) != nil else { return nil }
        // It stands on one line, whatever someone made of it.
        let name = String((said["name"] ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }).trimmingCharacters(in: .whitespaces)
        (self.key, self.name, isFresh, self.service) = (key, name.isEmpty ? "Fenir" : name, said["fresh"] == "1", service)
    }

    /// Each one once, always in the same order, so that nothing moves under a finger without need.
    static func list(_ all: [Nearby]) -> [Nearby] {
        var seen: Set<String> = []
        return all.sorted { ($0.name, $0.key, $0.service) < ($1.name, $1.key, $1.service) }.filter { seen.insert($0.key).inserted }
    }

    /// `before`: what was known of a Fenir. If it is this one, how it is reached from elsewhere stays.
    func place(at: [String], before: AppLink? = nil) -> URL? {
        var link = AppLink(key: key, at: at, name: name)
        if let before, before.key == key { (link.relay, link.address) = (before.relay, before.address) }
        return link.place
    }
}

/// How the app looks around in the network at home.
struct Around: Sendable {
    /// All that are there, again with each change. It ends when looking broke off.
    var look: @Sendable () -> AsyncStream<[Nearby]>
    /// Where one is now, if it answers there.
    var at: @Sendable (Nearby) async -> [String]
    static let nothing = Around(look: { AsyncStream { $0.finish() } }, at: { _ in [] })
}
