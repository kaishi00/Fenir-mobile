import Foundation

/// What a code that was scanned says: which Fenir, how to get there, and what for.
/// The same as `appLink` in Fenir's packages/protocol/src/reach.ts.
struct AppLink: Equatable, Codable, Sendable {
    /// Who the server is, if it is reached without an address.
    var key: String?
    var relay: String?
    /// Where it was reached straight when this was made.
    var at: [String] = []
    var address: String?
    /// An invitation's or the set-up's code.
    var code: String?
    /// What its computer calls itself. Only to show, and only this app writes it.
    var name: String?

    init(key: String, at: [String], address: String? = nil, name: String? = nil) { (self.key, self.at, self.address, self.name) = (key, at, address, name) }

    /// Where the server is, as the app keeps it: the same, without the code. Everything else in the app knows a server by
    /// its URL, and this one goes over `FarWay`. Nothing without the server's key.
    var place: URL? { link(nil) }
    /// For someone who is invited with the app. What the computer calls itself stays at home.
    func inviting(_ code: String, learned: Learned? = nil) -> URL? {
        var one = self
        one.name = nil
        if let learned {
            one.relay = learned.relay
            one.at += learned.at.filter { !at.contains($0) }
        }
        return one.link(code)
    }

    private func link(_ code: String?) -> URL? {
        guard let key else { return nil }
        var pairs = [("k", key)]
        if let relay { pairs.append(("r", relay)) }
        for one in at { pairs.append(("a", one)) }
        if let address { pairs.append(("u", address)) }
        if let name { pairs.append(("n", name)) }
        if let code { pairs.append(("c", code)) }
        return URL(string: "fenir://open#" + pairs.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&"))
    }

    init?(_ typed: String) {
        let link = typed.trimmingCharacters(in: .whitespacesAndNewlines), start = "fenir://open#"
        guard link.hasPrefix(start) else { return nil }
        for pair in link.dropFirst(start.count).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let value = parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding else { continue }
            switch parts[0] {
            case "k": key = value
            case "r": relay = value
            case "a": at.append(value)
            case "u": address = value
            case "c": code = value
            case "n": name = value
            default: continue // from a newer Fenir
            }
        }
        guard key != nil || address != nil else { return nil }
        if let key, key.wholeMatch(of: /[0-9a-f]{64}/) == nil { return nil }
        if let relay, URL(string: relay)?.scheme != "https" { return nil }
        if let address, !["https", "http"].contains(URL(string: address)?.scheme) { return nil }
        if !at.allSatisfy(Self.isPlace) { return nil }
    }

    static func isPlace(_ at: String) -> Bool { at.wholeMatch(of: /(\d{1,3}(\.\d{1,3}){3}|\[[0-9a-fA-F:.]+\]):\d{1,5}/) != nil }
}

extension URL {
    /// A server as `AppLink.place` gives it. Nothing for an ordinary address.
    /// Also with the path of something on it.
    var link: AppLink? { scheme == "fenir" ? AppLink("fenir://open#" + (fragment(percentEncoded: true) ?? "")) : nil }
    /// Where a browser would find the same server, if that is known.
    var forBrowsers: URL? {
        guard let link else { return self }
        return link.address.flatMap { URL(string: $0) }
    }
}

extension AppLink {
    /// Where the same server is now, by the address that it was found at.
    func again() async -> [String]? {
        guard let address = address.flatMap({ URL(string: $0) }), let found = try? await Address.find([address], patience: .zero, confirms: false), let link = found.place.link, link.key == key else { return nil }
        return link.at
    }
}
