import Foundation
import IrohLib

/// The way to a server without an address. It keeps one connection, which goes on when the phone changes networks,
/// and makes a new one when that is gone.
actor Far: Streams {
    struct Unreachable: LocalizedError { var errorDescription: String? { String(localized: "Fenir can’t be reached right now.") } }

    /// This phone's own key, which the server ties the sign-in to.
    private let secret: Data
    private let link: AppLink
    /// Where it was last.
    private var at: [String]
    /// Where else it may be, as it said itself.
    private var more: [String] = []
    private var relay: String?
    /// The relay that `own` was made with is another one.
    private var isOld = false
    private var own: Endpoint?
    private var now: Connection?
    private var opening: Task<Connection, Error>?
    /// How often a connection was given up.
    private var turn = 0
    /// Which connection this is, of all there were.
    private var number = 0
    private var over = false

    init(link: AppLink, secret: Data, said: Learned? = nil) {
        self.link = link
        at = link.at
        // Its last word counts, also that it uses none any more.
        relay = said.map(\.relay) ?? link.relay
        more = said?.at ?? []
        self.secret = secret
    }

    static func newSecret() -> Data { SecretKey.generate().toBytes() }

    /// How it goes at the moment, such as "straight 14 ms". Nothing without a connection.
    var way: String? {
        guard let now, now.closeReason() == nil, let path = now.paths().first(where: { $0.isSelected }) else { return nil }
        return "\(path.isRelay ? "relay" : "straight") \(path.rttMs) ms"
    }

    var isConnected: Bool { now != nil && now?.closeReason() == nil }

    private func connection() async throws -> Connection {
        if let now, now.closeReason() == nil { return now }
        if let opening { return try await opening.value }
        let task = Task { try await open() }, mine = turn
        opening = task
        defer { if mine == turn { opening = nil } }
        let new = try await task.value
        // It was given up meanwhile, and there may be another one.
        guard !over, mine == turn else { try? new.close(errorCode: 0, reason: Data()); throw Unreachable() }
        // Whoever waited for the same one comes by here too.
        if now !== new { (now, number) = (new, number + 1) }
        return new
    }

    private func open() async throws -> Connection {
        guard let key = link.key, !over else { throw Unreachable() }
        if isOld {
            // It can take a second to close if its relay doesn't answer, and nobody has to wait for that.
            if let old = own { Task { try? await old.close() } }
            (own, isOld) = (nil, false)
        }
        if own == nil {
            let relay = try relay.map { try RelayMode.customFromUrls(urls: [$0]) } ?? RelayMode.disabled()
            let new = try await Endpoint.bind(options: EndpointOptions(preset: presetMinimal(), secretKey: secret, relayMode: relay))
            guard !over else { try? await new.close(); throw Unreachable() }
            own = new
        }
        guard let own else { throw Unreachable() }
        let relay = relay, last = at + more.filter { !at.contains($0) }
        let connect: @Sendable ([String]) async throws -> Connection = { try await own.connect(addr: EndpointAddr(id: EndpointId.fromString(s: key), relayUrl: relay, addresses: $0), alpn: Data("fenir/1".utf8)) }
        // Its computer can have another address by now, which the name that someone typed still leads to, or which it says
        // itself in the network at home. Only a connection to the right one counts, and not where it might be.
        let first = First<(Connection, [String])>(of: 3)
        // One that comes second is closed again.
        let end: @Sendable (Result<(Connection, [String]), any Error>) -> Void = { if !first.end($0), case .success(let late) = $0 { try? late.0.close(errorCode: 0, reason: Data()) } }
        let again: @Sendable (@escaping @Sendable () async -> [String]?) -> Task<Void, Never> = { look in
            Task {
                end(await .of {
                    try await Task.sleep(for: .seconds(1))
                    guard let found = await look(), !Set(found).isSubset(of: last) else { throw Unreachable() }
                    return (try await connect(found), found)
                })
            }
        }
        let tries = [Task { end(await .of { (try await connect(last), last) }) }, again { [link] in await link.again() }, again { await Browse.at(key: key) }]
        defer { for one in tries { one.cancel() } }
        let found = try await first.value()
        if found.1 != last { at = found.1 }
        return found.0
    }

    func isFor(_ key: String?) -> Bool { link.key == key }
    func connect() async throws { _ = try await connection() }

    /// Counts from the next connection on. The one that there is stays.
    func learn(_ said: Learned) {
        more = said.at
        if relay != said.relay { (relay, isOld) = (said.relay, own != nil) }
    }

    func ask(_ request: Data, mayGo: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data {
        let now = try await connection()
        try Task.checkCancellation()
        let stream = try await now.openBi(), from = stream.recv()
        // Nobody waits for it any more, so it isn't asked.
        guard !Task.isCancelled, mayGo() else {
            try? await stream.send().reset(errorCode: 0)
            throw CancellationError()
        }
        // An answer can come before all of the request was read. The rest of that isn't wanted then, and the answer still is.
        Task {
            try? await stream.send().writeAll(buf: request)
            try? await stream.send().finish()
        }
        return { try await from.read(sizeLimit: 65536) }
    }

    private func stream(_ method: String, _ path: String, body: Data?, secret: String?) async throws -> BiStream {
        let stream = try await connection().openBi()
        try? await stream.send().writeAll(buf: Http.request(method, path, headers: secret.map { ["authorization": "Bearer \($0)"] } ?? [:], body: body))
        try? await stream.send().finish()
        return stream
    }

    func ask(_ method: String, _ path: String, body: Data? = nil, secret: String? = nil) async throws -> Http.Answer {
        let from = try await stream(method, path, body: body, secret: secret).recv()
        var all = Data()
        while true {
            let part = try await from.read(sizeLimit: 65536)
            if part.isEmpty { break }
            all += part
        }
        guard let answer = Http.answer(all) else { throw Unreachable() }
        return answer
    }

    /// Gives what comes on a stream that stays open, until it ends.
    func listen(_ path: String, secret: String, heard: @Sendable (Data) -> Void) async throws {
        let from = try await stream("GET", path, body: nil, secret: secret).recv()
        while !Task.isCancelled {
            let part = try await from.read(sizeLimit: 65536)
            if part.isEmpty { return }
            heard(part)
        }
    }

    /// The phone is on another network, as far as iOS says.
    func moved() async { await own?.networkChange() }

    /// It may be dead without anyone having said so.
    func drop() {
        turn += 1
        opening?.cancel()
        opening = nil
        try? now?.close(errorCode: 0, reason: Data())
        now = nil
    }

    func mark() -> Mark? {
        guard let now, now.closeReason() == nil else { return nil }
        return Mark(connection: number, arrived: now.stats().udpRxDatagrams)
    }

    func drop(ifNothingSince before: Mark) { if mark() == before { drop() } }

    /// Starts over with the next request, as after the app was opened anew.
    func close() async {
        try? now?.close(errorCode: 0, reason: Data())
        now = nil
        try? await own?.close()
        own = nil
    }

    /// For good: nothing that is still under way opens it again.
    func end() async {
        over = true
        opening?.cancel()
        await close()
    }
}
