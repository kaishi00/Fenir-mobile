import Foundation

/// What notifications ask of the person's own server, and the one thing they ask of the relay.
struct HomeServer: Sendable {
    /// `never`: it surely didn't get there. `unknown`: it may have.
    enum Trouble: Error, Equatable { case never, unknown, refused(Int) }
    typealias Ask = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let binding: PhoneBinding
    var ask: Ask = HomeServer.overTheNetwork

    static let overTheNetwork: Ask = { request in
        // `binding.server` with a path goes here as it is, also when that isn't an ordinary address.
        if let url = request.url, url.link != nil, let server = url.link?.place {
            let heard: Heard
            do { heard = try await Reach.way(to: server).ask(request.httpMethod ?? "GET", url.path(), headers: request.allHTTPHeaderFields ?? [:], body: request.httpBody, within: request.timeoutInterval) } catch is FarWay.NotSent { throw URLError(.cannotConnectToHost) }
            guard let response = HTTPURLResponse(url: url, statusCode: heard.status, httpVersion: nil, headerFields: heard.headers) else { throw URLError(.badServerResponse) }
            return (heard.body, response)
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    /// What counts now, which isn't always what was said: only the first answer does.
    func answer(_ said: String, to approval: String) async throws -> String {
        struct Answer: Decodable { struct Approval: Decodable { let answer: String }; let approval: Approval }
        // The ID came in a notification, so it can't be let into the address as it is.
        guard let id = UUID(uuidString: approval) else { throw Trouble.never }
        return try await home(Answer.self, "POST", "v1/approvals/\(id.uuidString.lowercased())", ["answer": said]).approval.answer
    }

    /// Has the server tell this phone. False if this Fenir has no relay for iPhones.
    func tellHere(token: Data, publicKey: Data, preview: Bool) async throws -> Bool {
        struct Relay: Decodable { let relay: URL? }
        struct Key: Decodable { let key: String }
        struct Address: Decodable { let endpoint: String }
        struct Keys: Encodable { let p256dh: String, auth: String }
        struct Subscription: Encodable { let endpoint: String, keys: Keys }
        struct Device: Encodable { let id: String, transport = "iphone", address: Subscription, preview: Bool }
        guard let relay = try await home(Relay.self, "GET", "v1/notices/relay").relay else { return false }
        let key = try await home(Key.self, "GET", "v1/notices/key").key
        // Nothing of the household goes there, and never the session's secret.
        let hex = token.map { String(format: "%02x", $0) }.joined()
        let address = try await send(Address.self, "POST", relay.appending(path: "v1/addresses"), ["token": hex, "key": key], secret: nil)
        let keys = Keys(p256dh: base64url(publicKey), auth: base64url(binding.auth))
        struct Nothing: Decodable {}
        _ = try await home(Nothing.self, "PUT", "v1/notices/device",
                           Device(id: binding.device, address: Subscription(endpoint: address.endpoint, keys: keys), preview: preview))
        return true
    }

    /// Has the server not tell this phone any more.
    func forgetHere() async throws {
        struct Nothing: Decodable {}
        do { _ = try await home(Nothing.self, "DELETE", "v1/notices/device/\(binding.device)") } catch Trouble.refused(404) {} // it didn't
    }

    private func home<T: Decodable>(_: T.Type, _ method: String, _ path: String, _ body: (some Encodable)? = String?.none) async throws -> T {
        try await send(T.self, method, binding.server.appending(path: path), body, secret: binding.secret)
    }

    private func send<T: Decodable>(_: T.Type, _ method: String, _ url: URL, _ body: (some Encodable)?, secret: String?) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        if let secret { request.setValue("Bearer \(secret)", forHTTPHeaderField: "authorization") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await ask(request) } catch let e as URLError {
            throw Self.unsent.contains(e.code) ? Trouble.never : Trouble.unknown
        } catch { throw Trouble.unknown }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Something between here and there can say 5xx after the server got it.
        guard (200..<300).contains(status) else { throw (400..<500).contains(status) ? Trouble.refused(status) : Trouble.unknown }
        guard let answer = try? JSONDecoder().decode(T.self, from: data) else { throw Trouble.unknown }
        return answer
    }

    /// No connection came about.
    private static let unsent: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
        .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
        .serverCertificateHasUnknownRoot, .appTransportSecurityRequiresSecureConnection, .badURL, .unsupportedURL,
    ]
}

func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}
