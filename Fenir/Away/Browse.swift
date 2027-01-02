import Foundation
import IrohLib
import Network

/// Looks in the network at home for what Fenir announces there, see its packages/server/src/away/announce.ts.
/// `_fenir._udp` is also in Support/Info.plist, or iOS refuses it.
enum Browse {
    private static let kind = "_fenir._udp"

    static let around = Around(look: look, at: { one in
        let at = await at(one.service)
        return await answers(one.key, at) ? at : []
    })

    @Sendable private static func look() -> AsyncStream<[Nearby]> {
        AsyncStream { into in
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: kind, domain: nil), using: NWParameters())
            browser.browseResultsChangedHandler = { all, _ in
                into.yield(Nearby.list(all.compactMap {
                    guard case .service(let name, _, _, _) = $0.endpoint, case .bonjour(let said) = $0.metadata else { return nil }
                    return Nearby(service: name, said.dictionary)
                }))
            }
            // Without permission it waits, and goes on by itself once it has that.
            browser.stateUpdateHandler = { if case .failed = $0 { into.finish() } }
            into.onTermination = { _ in browser.cancel() }
            browser.start(queue: .global(qos: .userInitiated))
        }
    }

    /// Nothing is sent there: the system finds the address, and that is all that is wanted. Its port is the one for IPv4.
    private static func at(_ service: String, within time: Duration = .seconds(4)) async -> [String] {
        let how = NWParameters.udp
        (how.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: .service(name: service, type: kind, domain: "local.", interface: nil), using: how), first = First<String>()
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                guard case .hostPort(.ipv4(let host), let port)? = connection.currentPath?.remoteEndpoint else { first.end(.failure(CancellationError())); return }
                first.end(.success(host.rawValue.map { "\($0)" }.joined(separator: ".") + ":\(port.rawValue)"))
            case .failed(let error): first.end(.failure(error))
            default: break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        let end = Task { try await Task.sleep(for: time); first.end(.failure(CancellationError())) }
        defer { end.cancel(); connection.stateUpdateHandler = nil; connection.cancel() }
        return await withTaskCancellationHandler { (try? await first.value()).map { [$0] } ?? [] } onCancel: { first.end(.failure(CancellationError())) }
    }

    /// The system remembers an address for a while after its computer went off, so only a connection tells whether the one
    /// with this key is there. It is made with a key of its own, which says nothing about this phone, and asks for nothing.
    private static func answers(_ key: String, _ at: [String], within time: Duration = .seconds(4)) async -> Bool {
        guard !at.isEmpty, let own = try? await Endpoint.bind(options: EndpointOptions(preset: presetMinimal(), secretKey: Far.newSecret(), relayMode: RelayMode.disabled())) else { return false }
        let first = First<Bool>()
        let work = Task {
            first.end(await .of {
                let its = try await own.connect(addr: EndpointAddr(id: EndpointId.fromString(s: key), relayUrl: nil, addresses: at), alpn: Data("fenir/1".utf8))
                try? its.close(errorCode: 0, reason: Data())
                return true
            })
        }
        let end = Task { try await Task.sleep(for: time); first.end(.failure(CancellationError())) }
        // That also ends an attempt that still waits, and nobody has to wait for it.
        defer { work.cancel(); end.cancel(); Task { try? await own.close() } }
        return await withTaskCancellationHandler { (try? await first.value()) ?? false } onCancel: { first.end(.failure(CancellationError())) }
    }

    /// Where the one with this key is now, if it is in the same network.
    static func at(key: String, within time: Duration = .seconds(8)) async -> [String]? {
        let first = First<[String]>()
        let work = Task {
            for await all in look() {
                guard let one = all.first(where: { $0.key == key }) else { continue }
                let at = await at(one.service)
                if !at.isEmpty { first.end(.success(at)); return }
            }
            first.end(.failure(CancellationError()))
        }
        let end = Task { try await Task.sleep(for: time); first.end(.failure(CancellationError())) }
        defer { work.cancel(); end.cancel() }
        return await withTaskCancellationHandler { try? await first.value() } onCancel: { first.end(.failure(CancellationError())) }
    }
}
