import Foundation

@MainActor final class AccountSource: OwnAccount {
    private let live: Live
    private let home: URL
    private let learned: () -> Learned?
    var me: Wire.Me { live.me }

    init(live: Live, home: URL, learned: @escaping () -> Learned?) { (self.live, self.home, self.learned) = (live, home, learned) }

    func about() async throws -> String { try await live.ask(Wire.Profile.self, "GET", "/v1/profile").text }
    func saveAbout(_ text: String, was: String) async throws -> String { try await live.ask(Wire.Profile.self, "PUT", "/v1/profile", ["text": text, "was": was]).text }

    func devices() async throws -> [Wire.Device] { try await live.ask(Wire.Devices.self, "GET", "/v1/devices").devices }
    func signOut(_ device: String) async throws { try await gone("/v1/devices/\(device)") }
    func change(password now: String, to next: String) async throws { _ = try await live.ask(Anything.self, "PUT", "/v1/me/password", ["now": now, "next": next]) }

    func people() async throws -> [Wire.Someone] { try await live.ask(Wire.People.self, "GET", "/v1/people").people }
    func invites() async throws -> [Wire.Invite] { try await live.ask(Wire.Invites.self, "GET", "/v1/invites").invites }
    func invite(_ name: String, as role: String) async throws -> Wire.NewInvite { try await live.ask(Wire.NewInvite.self, "POST", "/v1/invites", ["name": name, "role": role]) }
    func withdraw(_ invite: String) async throws { try await gone("/v1/invites/\(invite)") }

    func spent() async throws -> [Wire.Spent] {
        var asks = URLComponents()
        let since = Calendar.current.date(byAdding: .day, value: -29, to: Calendar.current.startOfDay(for: .now)) ?? .now
        asks.queryItems = [URLQueryItem(name: "since", value: String(Int(since.timeIntervalSince1970 * 1000))), URLQueryItem(name: "zone", value: TimeZone.current.identifier)]
        return try await live.ask(Wire.SpentDays.self, "GET", "/v1/tokens?\((asks.percentEncodedQuery ?? "").replacing("+", with: "%2B"))").days
    }
    func accountNames() async throws -> [String: String] {
        Dictionary(try await live.ask(Wire.ModelAccounts.self, "GET", "/v1/accounts").accounts.map { ($0.id, $0.name) }) { first, _ in first }
    }

    func link(_ code: String) -> URL? {
        // Whoever opens it may be anywhere, so what reaches Fenir from elsewhere goes first. An address at home doesn't.
        let learned = learned(), known = home.link, browsers = learned?.address ?? home.forBrowsers
        let relay = if let learned { learned.relay } else { known?.relay }
        if let known, browsers?.scheme != "https", browsers == nil || relay != nil { return known.inviting(code, learned: learned) }
        guard let browsers else { return nil }
        guard var link = URLComponents(url: browsers, resolvingAgainstBaseURL: false) else { return nil }
        (link.path, link.fragment) = ("/join", code)
        return link.url
    }

    /// One that isn't there any more went by itself, or from another device.
    private func gone(_ path: String) async throws {
        do { _ = try await live.ask(Anything.self, "DELETE", path) } catch let no as Refused where no.status == 404 {}
    }
}
