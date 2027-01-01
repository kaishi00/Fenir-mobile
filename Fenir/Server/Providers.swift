import Foundation
import Observation

/// Where a person's models come from, and how bots use the web. What was read last stays, so the pages show it at once.
/// Errors are sentences to show. Keys go to the server and are kept nowhere else.
@MainActor @Observable final class Providers {
    private(set) var accounts: [Wire.ModelAccount]?
    private(set) var chatgpt: Wire.ChatGPTPlan?
    private(set) var claude: Wire.ClaudePlan?
    private(set) var web: Wire.Web?
    @ObservationIgnored private let live: Live
    var isOwner: Bool { live.me.role == "owner" }
    /// A key or an address is tried before the server answers, which can take a while.
    private static let trying: TimeInterval = 180

    init(live: Live) { self.live = live }

    func load() async throws {
        async let some = live.ask(Wire.ModelAccounts.self, "GET", "/v1/accounts")
        async let gpt = live.ask(Wire.ChatGPTPlan.self, "GET", "/v1/chatgpt")
        async let claude = live.ask(Wire.ClaudePlan.self, "GET", "/v1/claude")
        let (accounts, plan, other) = try await (some.accounts, gpt, claude)
        if self.accounts != accounts { self.accounts = accounts }
        if chatgpt != plan { chatgpt = plan }
        if self.claude != other { self.claude = other }
    }

    // MARK: Keys and addresses

    /// One that is being added. The ID stays until it worked, so that a lost answer never adds it twice.
    struct Adding {
        fileprivate let id = Live.newID()
        /// What was sent when no answer came. It may be there, as it was then.
        fileprivate var lost: [String: JSON]?
    }

    func add(_ body: [String: JSON], _ adding: inout Adding) async throws -> Wire.ModelAccount {
        do {
            var one = try await live.ask(Wire.OneModelAccount.self, "POST", "/v1/accounts", body.merging(["id": .text(adding.id)]) { $1 }, within: Self.trying).account
            if let lost = adding.lost, lost != body {
                // What was taken out since then goes there too.
                let fixed: Set<String> = ["kind"], none = body["kind"] == .text("address") ? ["key": JSON.null, "models": .null] : [:]
                one = try await change(one.id, body.filter { !fixed.contains($0.key) }.merging(none) { mine, _ in mine })
            }
            took(one)
            return one
        } catch let no as NoAnswer {
            adding.lost = adding.lost ?? body
            throw no
        }
    }

    /// Only what differs is sent.
    @discardableResult func change(_ id: String, _ body: [String: JSON]) async throws -> Wire.ModelAccount {
        let one = try await live.ask(Wire.OneModelAccount.self, "PUT", "/v1/accounts/\(id)", body, within: Self.trying).account
        took(one)
        return one
    }

    func share(_ id: String, _ body: [String: JSON]) async throws {
        took(try await live.ask(Wire.OneModelAccount.self, "PUT", "/v1/accounts/\(id)/share", body).account)
    }

    func remove(_ id: String) async throws {
        try await gone("/v1/accounts/\(id)")
        accounts?.removeAll { $0.id == id }
    }

    private func took(_ one: Wire.ModelAccount) {
        if let at = accounts?.firstIndex(where: { $0.id == one.id }) { accounts?[at] = one } else { accounts = (accounts ?? []) + [one] }
    }

    @discardableResult private func gone(_ path: String) async throws -> String? {
        do { return try await live.ask(Wire.Left.self, "DELETE", path).note } catch let no as Refused where no.status == 404 { return nil }
    }

    // MARK: Plans

    /// The provider's own page, where the person signs in.
    func beginChatGPT() async throws -> URL {
        let page = try await live.ask(Wire.SignInPage.self, "POST", "/v1/chatgpt/sign-in").url
        guard let url = URL(string: page), url.scheme == "https" else { throw Refused(status: 0, why: String(localized: "That isn’t OpenAI’s page.")) }
        return url
    }
    /// `address`: where OpenAI sent the browser at the end.
    func finishChatGPT(_ address: String) async throws {
        do { _ = try await live.ask(Anything.self, "POST", "/v1/chatgpt/sign-in/finish", ["address": address], within: Self.trying) } catch let no as Refused {
            // The first try may have worked, with its answer lost.
            guard try await isInChatGPT() else { throw no }
        }
        chatgpt?.signedIn = true
    }
    func isInChatGPT() async throws -> Bool {
        let now = try await live.ask(Wire.ChatGPTPlan.self, "GET", "/v1/chatgpt")
        if chatgpt != now { chatgpt = now }
        return now.allowed && now.signedIn
    }

    func beginClaude() async throws -> Wire.ClaudeSays { heard(try await live.ask(Wire.ClaudeSays.self, "POST", "/v1/claude/sign-in", within: Self.trying)) }
    func whatClaudeSays() async throws -> Wire.ClaudeSays { heard(try await live.ask(Wire.ClaudeSays.self, "GET", "/v1/claude/sign-in")) }
    func tellClaude(_ line: String, _ id: String) async throws -> Wire.ClaudeSays {
        do { return heard(try await live.ask(Wire.ClaudeSays.self, "POST", "/v1/claude/sign-in/type", ["id": id, "text": line], within: Self.trying)) } catch let no as Refused {
            let now = try await live.ask(Wire.ClaudePlan.self, "GET", "/v1/claude")
            guard now.on, now.signedIn else { throw no }
            claude = now
            return Wire.ClaudeSays(signedIn: true)
        }
    }
    private func heard(_ says: Wire.ClaudeSays) -> Wire.ClaudeSays {
        if says.signedIn == true { claude?.signedIn = true }
        return says
    }

    /// Gives what the person has to know after it, if anything.
    func signOutOfChatGPT() async throws -> String? {
        let note = try await gone("/v1/chatgpt")
        chatgpt?.signedIn = false
        return note
    }
    func signOutOfClaude() async throws -> String? {
        let note = try await gone("/v1/claude")
        claude?.signedIn = false
        return note
    }

    /// What the owner lets others do.
    func letOthersUseChatGPT(_ on: Bool) async throws {
        _ = try await live.ask(Anything.self, "PUT", "/v1/chatgpt/others", ["on": on])
        chatgpt?.others = on
    }
    func letPeopleUseClaude(_ on: Bool) async throws {
        _ = try await live.ask(Anything.self, "PUT", "/v1/claude/plans", ["on": on])
        claude?.on = on
    }

    // MARK: The web

    func loadWeb() async throws {
        let now = try await live.ask(Wire.Web.self, "GET", "/v1/web")
        if web != now { web = now }
    }
    /// A service is tried before it is saved.
    func changeWeb(_ body: [String: JSON]) async throws {
        do { web = try await live.ask(Wire.Web.self, "PUT", "/v1/web", body, within: Self.trying) } catch {
            try? await loadWeb() // it may have changed all the same, here or on another device
            throw error
        }
    }
    /// The server takes the whole list, and refuses it if another device changed it meanwhile.
    func changeHome(_ f: ([String]) -> [String]) async throws {
        try await loadWeb()
        let was = web?.owner?.home ?? []
        try await changeWeb(["home": .list(f(was)), "was": .list(was)])
    }
}

/// What goes into a change where null means something else than nothing.
enum JSON: Encodable, Equatable, Sendable {
    case text(String), yes(Bool), number(Int), list([String]), numbers([Int]), all([String: JSON]), null

    func encode(to encoder: any Encoder) throws {
        var one = encoder.singleValueContainer()
        switch self {
        case .text(let x): try one.encode(x)
        case .yes(let x): try one.encode(x)
        case .number(let x): try one.encode(x)
        case .list(let x): try one.encode(x)
        case .numbers(let x): try one.encode(x)
        case .all(let x): try one.encode(x)
        case .null: try one.encodeNil()
        }
    }
}
