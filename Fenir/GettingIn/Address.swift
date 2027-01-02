import Foundation

/// What someone typed or pasted to say where their Fenir is: an address, or the link of an invitation.
struct Address: Equatable, Sendable {
    enum Trouble: Error, Equatable {
        case unreadable
        /// Without encryption a password would go through networks of others.
        case unencrypted
    }

    /// Where it can be, the best first.
    var places: [URL]
    /// The code of an invitation. It stands behind the #, which no server ever gets.
    var code: String?

    /// Whether it can only be reached while Tailscale is on, whatever network the phone is in.
    var needsTailscale: Bool {
        guard let host = places.first?.host()?.lowercased() else { return false }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        return host.hasSuffix(".ts.net") || parts.count == 4 && !parts.contains(nil) && parts[0] == 100 && (64...127).contains(parts[1] ?? 0)
    }

    /// Where a server listens if nobody said otherwise.
    static let usualPort = 8420

    init(_ typed: String) throws(Trouble) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines), hasScheme = text.contains("://")
        guard !text.isEmpty, !text.contains(where: \.isWhitespace), let all = URLComponents(string: hasScheme ? text : "https://" + text),
              let host = all.host, !host.isEmpty, all.user == nil, all.password == nil, let scheme = all.scheme?.lowercased(), ["http", "https"].contains(scheme) else { throw .unreadable }
        func place(_ scheme: String, _ port: Int?) -> URL? {
            var one = URLComponents()
            (one.scheme, one.host, one.port) = (scheme, host, port)
            return one.url
        }
        let isNear = Self.isNear(host)
        if hasScheme, scheme == "http" {
            guard isNear else { throw .unencrypted }
            places = [place("http", all.port)].compactMap(\.self)
        } else {
            places = [place("https", all.port)].compactMap(\.self)
            if !hasScheme, isNear, let near = place("http", all.port ?? Self.usualPort) { places.append(near) }
        }
        if places.isEmpty { throw .unreadable }
        code = all.path == "/join" ? all.fragment.flatMap { $0.isEmpty ? nil : $0 } : nil
    }

    /// Whether what goes there stays at home, or in a private network that encrypts by itself, such as Tailscale's.
    /// The same are allowed in Support/Info.plist, or iOS refuses them.
    static func isNear(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.contains(":") {
            return host == "::1" || host.range(of: "^f[cd][0-9a-f]{2}:", options: .regularExpression) != nil || host.range(of: "^fe[89ab][0-9a-f]:", options: .regularExpression) != nil
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
            let n = parts.compactMap { UInt8($0) }
            guard n.count == 4 else { return false }
            return n[0] == 10 || n[0] == 127 || n[0] == 172 && (16...31).contains(n[1]) || n[0] == 192 && n[1] == 168 || n[0] == 169 && n[1] == 254 || n[0] == 100 && (64...127).contains(n[1])
        }
        // A number alone is an address too, written in another way.
        return parts.count == 1 && parts[0].contains(where: \.isLetter) && !host.hasPrefix("0x") || host.hasSuffix(".local")
    }

    /// The first place where a Fenir answers. All are asked at once, and a better one that is slower still counts first.
    static func find(_ places: [URL], way: @escaping @Sendable (URL) -> any Way = { AddressWay($0) }, patience: Duration = .seconds(20)) async -> (place: URL, house: Wire.House)? {
        let asked = places.map { place in Task { await look(at: place, over: way(place), patience: patience) } }
        defer { for task in asked { task.cancel() } }
        for (place, task) in zip(places, asked) { if let house = await task.value { return (place, house) } }
        return nil
    }

    /// The first time, iOS asks whether the app may look on the network at home, and says that there is none until the person
    /// has answered. So that isn't taken for a no right away.
    private static func look(at place: URL, over way: any Way, patience: Duration) async -> Wire.House? {
        let start = ContinuousClock.now
        while !Task.isCancelled {
            do {
                let heard = try await way.ask("GET", "/v1/house", headers: [:], body: nil, within: 10)
                return heard.status == 200 ? try? JSONDecoder().decode(Wire.House.self, from: heard.body) : nil
            } catch let error as URLError where error.code == .notConnectedToInternet && isNear(place.host() ?? "") && ContinuousClock.now - start < patience {
                try? await Task.sleep(for: .seconds(1))
            } catch { return nil }
        }
        return nil
    }
}
