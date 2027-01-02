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
    /// Who the server has to be, if whoever gave the address said that too.
    var key: String?
    /// The code sets up a new Fenir, and isn't an invitation's.
    var isStart = false

    /// Whether it can only be reached while Tailscale is on, whatever network the phone is in.
    var needsTailscale: Bool {
        guard let host = places.first?.forBrowsers?.host()?.lowercased() else { return false }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        return host.hasSuffix(".ts.net") || parts.count == 4 && !parts.contains(nil) && parts[0] == 100 && (64...127).contains(parts[1] ?? 0)
    }

    /// Whether the code looks as Fenir makes them: 32 random bytes for an invitation, or 12 letters and digits to type,
    /// see `newSecret` and `typedCode` in its packages/server.
    var hasFenirsCode: Bool { code?.wholeMatch(of: /[A-Za-z0-9_-]{43}|([A-Z0-9]-?){12}/) != nil }

    /// Where a server listens if nobody said otherwise.
    static let usualPort = 8420

    init(_ typed: String) throws(Trouble) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines), hasScheme = text.contains("://")
        if text.hasPrefix("fenir:") {
            guard let link = AppLink(text), let place = link.place ?? link.address.flatMap({ URL(string: $0) }) else { throw .unreadable }
            if place.link == nil { // it says no more than an address
                self = try Address(place.absoluteString)
                code = link.code
            } else { (places, code) = ([place], link.code) }
            return
        }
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
        let said = all.fragment.flatMap { $0.isEmpty ? nil : $0 }
        code = all.path == "/join" ? said : nil
        // What a new Fenir shows at the end of installing it: its code, who it is, and where its encrypted way is open.
        if all.path == "/start", let parts = said?.split(separator: ".", omittingEmptySubsequences: false).map(String.init) {
            (code, isStart) = (parts[0], true)
            if parts.count == 3, isNear, let near = place("http", all.port ?? (hasScheme ? nil : Self.usualPort)) {
                guard let port = UInt16(parts[2]), AppLink("fenir://open#k=\(parts[1])") != nil else { throw .unreadable }
                key = parts[1]
                // A name is asked first, and then has to be that one.
                let link = AppLink(key: parts[1], at: ["\(host):\(port)"], address: near.absoluteString).place
                places = [link.flatMap { $0.link == nil ? nil : $0 } ?? near]
            }
        }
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

    struct Found: Equatable, Sendable {
        /// Where it is from now on. At home that is its encrypted way.
        var place: URL
        var isSetUp: Bool
    }
    /// A Fenir is there, and its encrypted way isn't open.
    struct NotOpen: Error {}

    /// The first place where a Fenir answers. All are asked at once, and a better one that is slower still counts first.
    /// `numbers`: the IP addresses that a name has. `confirms`: whether an encrypted way has to answer too.
    /// `key`: who it has to be.
    static func find(_ places: [URL], way: @escaping @Sendable (URL) -> any Way = { AddressWay($0) }, numbers: @escaping @Sendable (String) async -> [String] = Numbers.of, key: String? = nil, patience: Duration = .seconds(20), confirms: Bool = true) async throws(NotOpen) -> Found? {
        let asked = places.map { place in Task { await look(at: place, over: way, numbers, key, patience, confirms) } }
        defer { for task in asked { task.cancel() } }
        var isThere = false
        for task in asked {
            switch await task.value {
            case .success(let found): if let found { return found }
            case .failure: isThere = true
            }
        }
        if isThere { throw NotOpen() }
        return nil
    }

    /// The first time, iOS asks whether the app may look on the network at home, and says that there is none until the person
    /// has answered. So that isn't taken for a no right away.
    private static func look(at place: URL, over way: @Sendable (URL) -> any Way, _ numbers: @Sendable (String) async -> [String], _ only: String?, _ patience: Duration, _ confirms: Bool) async -> Result<Found?, NotOpen> {
        if let only, let its = place.link?.key, its != only { return .success(nil) }
        let start = ContinuousClock.now
        while !Task.isCancelled {
            let isLate = ContinuousClock.now - start >= patience
            do {
                let heard = try await way(place).ask("GET", "/v1/house", headers: [:], body: nil, within: 10)
                guard heard.status == 200, let house = try? JSONDecoder().decode(Wire.House.self, from: heard.body) else { return .success(nil) }
                guard let host = place.host(), place.scheme == "http", !isHere(host) else { return .success(Found(place: place, isSetUp: house.setUp)) }
                // Without encryption it is only asked who it is. All else goes to the one that has this key.
                if let key = house.key, let port = house.port, only == nil || key == only {
                    let link = AppLink(key: key, at: await numbers(host).map { "\($0):\(port)" }, address: place.absoluteString)
                    if !link.at.isEmpty, let encrypted = link.place, encrypted.link != nil {
                        if !confirms { return .success(Found(place: encrypted, isSetUp: house.setUp)) }
                        // Something between them can hold it back, and then nobody types a password for nothing.
                        if let its = try? await way(encrypted).ask("GET", "/v1/house", headers: [:], body: nil, within: 10), its.status == 200,
                           let house = try? JSONDecoder().decode(Wire.House.self, from: its.body) { return .success(Found(place: encrypted, isSetUp: house.setUp)) }
                    }
                }
                if isLate { return .failure(NotOpen()) }
            } catch let error as URLError where error.code == .notConnectedToInternet && isNear(place.host() ?? "") && !isLate {} catch {
                // The same question holds back an encrypted way, and there nothing says why.
                if place.link == nil || isLate { return .success(nil) }
            }
            try? await Task.sleep(for: min(.seconds(1), patience / 4))
        }
        return .success(nil)
    }
    /// What goes there never leaves the phone.
    static func isHere(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        return ["localhost", "::1", "[::1]"].contains(host.lowercased()) || parts.count == 4 && !parts.contains(nil) && parts[0] == 127
    }
}

/// The IP addresses behind a name at home.
enum Numbers {
    static func of(_ host: String) async -> [String] { await Task.detached { look(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) }.value }

    private static func look(_ host: String) -> [String] {
        var hints = addrinfo(), first: UnsafeMutablePointer<addrinfo>?
        #if canImport(Darwin)
        hints.ai_socktype = SOCK_DGRAM
        #else
        hints.ai_socktype = Int32(SOCK_DGRAM.rawValue)
        #endif
        guard getaddrinfo(host, nil, &hints, &first) == 0 else { return [] }
        defer { freeaddrinfo(first) }
        var all: [String] = [], next = first
        while let one = next?.pointee {
            next = one.ai_next
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(one.ai_addr, one.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            // One that only holds on one of the phone's networks has that after a %, which nobody else reads.
            let number = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if number.contains("%") { continue }
            let place = number.contains(":") ? "[\(number)]" : number
            if !all.contains(place) { all.append(place) }
        }
        return all
    }
}
