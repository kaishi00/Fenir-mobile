import Foundation
import Observation

/// The way in, step by step: where Fenir is, then who the person is.
@MainActor @Observable final class Gate {
    enum Step: Equatable {
        case place, none, new, signIn, forgot, code
        /// The code is good. `by`: who invited them. Without one they get a new password.
        case join(name: String, by: String?)
    }
    /// What it is waiting for.
    enum Busy: Equatable { case looking, checking }

    private(set) var step = Step.place
    private(set) var busy: Busy?
    /// Why it didn't go on.
    private(set) var problem: String?
    var place = ""
    var name = ""
    var password = ""
    var code = ""
    var newPassword = ""
    /// What happened before, such as that the phone was signed out.
    let told: String?
    /// To the example household.
    let lookAround: () -> Void

    private(set) var server: URL?
    /// The code came with the link, so nobody typed it.
    private var codeCame = false
    private let device: String
    private let way: @Sendable (URL) -> any Way
    private let done: (Wire.Me, URL, String) throws -> Void
    private let remember: (String?) -> Void

    static let shortest = 10

    init(told: String? = nil, before: String? = nil, device: String, way: @escaping @Sendable (URL) -> any Way = { AddressWay($0) },
         remember: @escaping (String?) -> Void = { _ in }, lookAround: @escaping () -> Void = {}, done: @escaping (Wire.Me, URL, String) throws -> Void) {
        self.told = told
        self.device = device
        self.way = way
        self.remember = remember
        self.lookAround = lookAround
        self.done = done
        place = before ?? ""
    }

    func go(to step: Step) {
        guard busy == nil else { return }
        self.step = step
        problem = nil
    }

    func back() {
        switch step {
        case .place: break
        case .none, .new, .signIn: go(to: .place)
        case .forgot: go(to: .signIn)
        case .code: go(to: .forgot)
        case .join: go(to: codeCame ? .place : .code)
        }
    }

    private func work(_ what: Busy, _ f: @escaping @MainActor () async throws -> Void) {
        guard busy == nil else { return }
        busy = what
        problem = nil
        Task {
            do { try await f() } catch let no as Refused { problem = no.why } catch is NoAnswer {
                problem = String(localized: "Fenir doesn’t answer. Try again when it’s back.")
            } catch { problem = String(localized: "This phone couldn’t save that you’re signed in. Try again.") }
            busy = nil
        }
    }

    // MARK: Where it is

    func find() {
        let address: Address
        do { address = try Address(place) } catch .unencrypted {
            problem = String(localized: "That address isn’t encrypted, so your password could be read on its way. Use one that begins with https.")
            return
        } catch {
            problem = place.trimmingCharacters(in: .whitespaces).isEmpty ? String(localized: "Type its address first.") : String(localized: "That doesn’t look like an address.")
            return
        }
        work(.looking) { [self] in
            guard let found = await Address.find(address.places, way: way) else {
                problem = String(localized: "There’s no Fenir at that address. Is its computer on, and is this phone in the same network?")
                return
            }
            server = found.place
            remember(found.place.absoluteString)
            if let code = address.code {
                self.code = code
                codeCame = true
                // The link has done its work, and holds a code that nobody has to see again.
                place = found.place.absoluteString
                try await look()
            } else { step = found.house.setUp ? .signIn : .new }
        }
    }

    private var asker: Asker? { server.map { Asker(way: way($0)) } }

    // MARK: Who it is

    private struct Who: Encodable { var name, code: String?; var password, device: String; var keep = "secret" }

    func signIn() {
        let name = self.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return problem = String(localized: "Type your name first.") }
        guard !password.isEmpty else { return problem = String(localized: "Type your password first.") }
        work(.checking) { [self] in
            guard let asker, let server else { return }
            try await enter(asker.ask(Wire.SignedIn.self, "POST", "/v1/sign-in", Who(name: name, password: password, device: device)), at: server)
        }
    }

    func useCode() {
        codeCame = false
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else { return problem = String(localized: "Type the code first.") }
        work(.checking) { [self] in try await look() }
    }

    private func look() async throws {
        struct Found: Decodable { var name: String; var by: String? }
        guard let asker else { return }
        do {
            let found = try await asker.ask(Found.self, "POST", "/v1/join/look", ["code": code.trimmingCharacters(in: .whitespaces)])
            name = found.name
            newPassword = ""
            step = .join(name: found.name, by: found.by)
        } catch let no as Refused where no.status == 403 {
            throw Refused(status: 403, why: codeCame ? String(localized: "This link doesn’t work any more. Ask whoever sent it for a new one.") : String(localized: "That code doesn’t work. A code works once, within an hour."))
        }
    }

    func join() {
        guard newPassword.count >= Self.shortest else {
            return problem = newPassword.isEmpty ? String(localized: "Choose a password first.") : String(localized: "Make it a little longer. A short sentence is easy to remember.")
        }
        work(.checking) { [self] in
            guard let asker, let server else { return }
            do {
                try await enter(asker.ask(Wire.SignedIn.self, "POST", "/v1/join", Who(code: code.trimmingCharacters(in: .whitespaces), password: newPassword, device: device)), at: server)
            } catch is NoAnswer {
                // The code works once, so it may be used up. The password tells.
                password = newPassword
                step = .signIn
                throw Refused(status: 0, why: String(localized: "No answer came, so your password may be saved or not. Sign in with it to find out."))
            }
        }
    }

    private func enter(_ signed: Wire.SignedIn, at server: URL) async throws {
        let asker = Asker(way: way(server), secret: signed.secret)
        do {
            try done(await asker.ask(Wire.Me.self, "GET", "/v1/me"), server, signed.secret)
        } catch {
            // Nobody uses this session, so it doesn't stay in their list of devices.
            Task { _ = try? await asker.ask(Anything.self, "DELETE", "/v1/sign-in") }
            throw error is CancellationError ? NoAnswer() : error
        }
        (password, newPassword, code) = ("", "", "")
    }
}
