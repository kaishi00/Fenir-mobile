import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How a server said last that it is reached, for this phone to get there from elsewhere too.
struct Learned: Codable, Equatable, Sendable {
    var relay: String?
    var at: [String] = []
    /// The owner's own, such as Tailscale's.
    var address: URL?

    /// Only what can be used. Another server's key means that it isn't about this one.
    init?(_ said: Wire.Away, for server: URL) {
        guard let link = server.link, let key = link.key, said.key == nil || said.key == key else { return nil }
        relay = said.relay.flatMap { URL(string: $0)?.scheme == "https" ? $0 : nil }
        at = (said.at ?? []).filter(AppLink.isPlace)
        // Without encryption nobody there could be told from the real one.
        address = said.address.flatMap { URL(string: $0) }.flatMap { $0.scheme == "https" && $0.host() != nil ? $0 : nil }
    }
}

/// The encrypted way to the one that has the key, and the owner's own address where that doesn't get through.
final class EitherWay: Way {
    private let far: FarWay
    private let other: @Sendable () -> (any Way)?
    /// How long the better one may take to connect while there is another.
    nonisolated(unsafe) var patience: Duration
    private let lock = NSLock()
    private nonisolated(unsafe) var failed: ContinuousClock.Instant?

    init(_ far: FarWay, patience: Duration = .seconds(3), other: @escaping @Sendable () -> (any Way)?) { (self.far, self.patience, self.other) = (far, patience, other) }

    /// Only who has the key answers there. At an address that could be somebody else by now.
    var surest: any Way { far }

    func moved() async {
        lock.withLock { failed = nil }
        await far.moved()
    }

    /// Nothing if it is the first one, or there is no other.
    private func instead() async throws -> (any Way)? {
        guard let other = other() else { return nil }
        // Nobody waits again for what just didn't get through. It goes on trying, and counts as soon as it is there.
        let isLate = lock.withLock { failed.map { ContinuousClock.now - $0 < .seconds(30) } ?? false }
        let isOpen = await far.isOpen(within: isLate ? .zero : patience)
        // Somebody who doesn't want it any more didn't wait for all of that, so it says nothing of the way.
        try Task.checkCancellation()
        if !isLate || isOpen { lock.withLock { failed = isOpen ? nil : .now } }
        return isOpen ? nil : other
    }

    private func go<T: Sendable>(_ f: @Sendable (any Way) async throws -> T) async throws -> T {
        guard let other = try await instead() else {
            // The connection that there was turned out to be dead, and nothing was sent over it.
            do { return try await f(far) } catch let error as FarWay.NotSent {
                guard let other = other() else { throw error }
                return try await f(other)
            }
        }
        // Without a connection it surely wasn't sent, so the first one may still do it.
        do { return try await f(other) } catch let error as URLError where Self.neverThere.contains(error.code) { return try await f(far) }
    }
    private static let neverThere: Set<URLError.Code> = [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet]

    func ask(_ method: String, _ path: String, headers: [String: String], body: Data?, within seconds: TimeInterval) async throws -> Heard {
        try await go { try await $0.ask(method, path, headers: headers, body: body, within: seconds) }
    }
    func load(_ path: String, headers: [String: String], to file: URL) async throws -> Int {
        try await go { try await $0.load(path, headers: headers, to: file) }
    }
    func listen(_ path: String, headers: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            let task = Task { [self] in
                do {
                    guard let other = try await instead() else {
                        for try await piece in far.listen(path, headers: headers) { into.yield(piece) }
                        return into.finish()
                    }
                    do { for try await piece in other.listen(path, headers: headers) { into.yield(piece) } } catch let error as URLError where Self.neverThere.contains(error.code) {
                        for try await piece in far.listen(path, headers: headers) { into.yield(piece) }
                    }
                    into.finish()
                    // It closes with its way, which may have no other user by now.
                    withExtendedLifetime(other) {}
                } catch { into.finish(throwing: error) }
            }
            into.onTermination = { _ in task.cancel() }
        }
    }
}
