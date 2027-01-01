import Foundation

/// Where OpenAI sends the browser after signing in: an address on the computer that the browser runs on. Here that is the
/// phone, so the app listens there and hands it to the server. Anything else that asks there is turned away.
struct Landing: Equatable, Sendable {
    let port: UInt16
    private let path: String
    private let state: String
    private let host: String

    /// `page`: the provider's page, which names where it leads to.
    init?(_ page: URL) {
        func items(_ url: URL) -> [URLQueryItem] { URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        func value(_ name: String) -> String? { items(page).first { $0.name == name }?.value }
        guard let to = value("redirect_uri").flatMap(URL.init), to.scheme == "http", let host = to.host(), ["localhost", "127.0.0.1"].contains(host),
              let port = to.port.flatMap(UInt16.init(exactly:)), let state = value("state"), !state.isEmpty else { return nil }
        (self.port, path, self.state, self.host) = (port, to.path(), state, host)
    }

    /// The whole address, if this is the browser at the end of this very sign-in. `head`: what it asked with.
    func address(_ head: String) -> String? {
        let first = head.prefix { !$0.isNewline }.split(separator: " ")
        guard first.count == 3, first[0] == "GET", first[1].hasPrefix("/"), let asked = URLComponents(string: "http://\(host):\(port)\(first[1])"),
              asked.path == path, asked.queryItems?.first(where: { $0.name == "state" })?.value == state else { return nil }
        return asked.string
    }

    /// What the browser shows.
    static func page(_ found: Bool) -> Data {
        let words = found ? String(localized: "Fenir has it. You can close this page.") : String(localized: "Nothing is here.")
        let html = "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width\"><body style=\"font:17px -apple-system;padding:32px\">\(words)"
        let status = found ? "200 OK" : "404 Not Found"
        return Data("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n\(html)".utf8)
    }
}
