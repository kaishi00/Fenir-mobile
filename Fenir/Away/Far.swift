import Foundation
import IrohLib

/// The way to a server without an address. It keeps one connection, which goes on when the phone changes networks,
/// and makes a new one when that is gone.
actor Far {
    struct Unreachable: LocalizedError { var errorDescription: String? { String(localized: "Fenir can’t be reached right now.") } }

    /// This phone's own key, which the server ties the sign-in to.
    private let secret: Data
    private let link: AppLink
    private var own: Endpoint?
    private var now: Connection?
    private var opening: Task<Connection, Error>?
    private var over = false

    init(link: AppLink, secret: Data) {
        self.link = link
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
        let task = Task { try await open() }
        opening = task
        defer { opening = nil }
        let new = try await task.value
        guard !over else { try? new.close(errorCode: 0, reason: Data()); throw Unreachable() }
        now = new
        return new
    }

    private func open() async throws -> Connection {
        guard let key = link.key, !over else { throw Unreachable() }
        if own == nil {
            let relay = try link.relay.map { try RelayMode.customFromUrls(urls: [$0]) } ?? RelayMode.disabled()
            let new = try await Endpoint.bind(options: EndpointOptions(preset: presetMinimal(), secretKey: secret, relayMode: relay))
            guard !over else { try? await new.close(); throw Unreachable() }
            own = new
        }
        guard let own else { throw Unreachable() }
        return try await own.connect(addr: EndpointAddr(id: EndpointId.fromString(s: key), relayUrl: link.relay, addresses: link.at), alpn: Data("fenir/1".utf8))
    }

    private func stream(_ method: String, _ path: String, body: Data?, secret: String?) async throws -> BiStream {
        let stream = try await connection().openBi()
        // An answer can come before all of the request was read. The rest of that isn't wanted then, and the answer still is.
        try? await stream.send().writeAll(buf: Http.request(method, path, body: body, secret: secret))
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
