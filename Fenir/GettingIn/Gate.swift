import Foundation
import Observation

/// The way in, step by step: where Fenir is, then who the person is.
@MainActor @Observable final class Gate {
    enum Step: Equatable {
        case place, none, signIn, forgot, code
        /// Nobody has set this Fenir up. First its code, then who they are.
        case new, yourself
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
    private(set) var told: String?
    /// What came out since this page is here, on whatever step the person is by now.
    private(set) var late: String?
    /// What says at home that it is a Fenir, and answers.
    var nearby: [Nearby] { announced.filter { answering.contains($0) } }
    private var announced: [Nearby] = []
    private var answering: Set<Nearby> = []
    @ObservationIgnored private var checks: [Nearby: Task<Void, Never>] = [:]
    /// The one from last time first, then those that wait to be set up.
    var around: [Nearby] { nearby.filter(knows) + nearby.filter { !knows($0) && $0.isFresh } + nearby.filter { !knows($0) && !$0.isFresh } }
    func tell(_ words: String) { (told, late) = (words, words) }
    /// To the example household.
    let lookAround: () -> Void

    private(set) var server: URL?
    /// The code came with the link, so nobody typed it.
    private var codeCame = false
    /// The code that the name on the page belongs to, whatever is typed since.
    private var accepted = ""
    /// Another page took its place. What it still waits for signs nobody in.
    private var over = false
    private let device: String
    private let way: @Sendable (URL) -> any Way
    private let numbers: @Sendable (String) async -> [String]
    private let patience: Duration
    private let network: Around
    /// How often each one in the network is asked whether it is still there.
    private let every: Duration
    /// The last one says whether this page is still there.
    private let done: (Wire.Me, URL, String, @escaping @MainActor () -> Bool) async throws -> Void
    private let remember: (String?) -> Void

    static let shortest = 10

    /// A name as one word of a command, whatever is in it.
    nonisolated static func forShell(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "name" }
        if name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) { return name }
        return "\"\(name.map { "\"\\$`".contains($0) ? "\\\($0)" : String($0) }.joined())\""
    }

    init(told: String? = nil, before: String? = nil, device: String, way: @escaping @Sendable (URL) -> any Way = { AddressWay($0) }, numbers: @escaping @Sendable (String) async -> [String] = Numbers.of, patience: Duration = .seconds(20), around: Around = .nothing, every: Duration = .seconds(5),
         remember: @escaping (String?) -> Void = { _ in }, lookAround: @escaping () -> Void = {}, done: @escaping (Wire.Me, URL, String, @escaping @MainActor () -> Bool) async throws -> Void) {
        self.told = told
        self.device = device
        self.way = way
        self.numbers = numbers
        self.patience = patience
        network = around
        self.every = every
        self.remember = remember
        self.lookAround = lookAround
        self.done = done
        if let server = before.flatMap({ URL(string: $0) }), server.link != nil { (known, place) = (server, Self.shown(server)) } else { place = before ?? "" }
    }

    /// Who was at the address that stands there. An address alone doesn't say that, and someone else could answer at it.
    private var known: URL?
    private static func shown(_ server: URL) -> String { server.forBrowsers?.absoluteString ?? server.link.map { $0.name ?? "Fenir" } ?? server.absoluteString }

    func end() { over = true }

    func go(to step: Step) {
        guard busy == nil else { return }
        self.step = step
        problem = nil
    }

    func back() {
        switch step {
        case .place: break
        case .none, .new, .signIn: go(to: .place)
        case .yourself: go(to: .new)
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
        let known = known.flatMap { Self.shown($0) == place.trimmingCharacters(in: .whitespacesAndNewlines) ? $0 : nil }
        let address: Address
        // One that was found by itself may have only a name, which needn't be an address too.
        let named = known.flatMap { $0.forBrowsers == nil ? $0.absoluteString : nil }
        do { address = if let named, (try? Address(place)) == nil { try Address(named) } else { try Address(place) } } catch .unencrypted {
            problem = String(localized: "That address isn’t encrypted, so your password could be read on its way. Use one that begins with https.")
            return
        } catch {
            problem = place.trimmingCharacters(in: .whitespaces).isEmpty ? String(localized: "Type its address first.") : String(localized: "That doesn’t look like an address.")
            return
        }
        work(.looking) { [self] in try await look(for: address, known) }
    }

    /// Goes on for as long as the page that shows them is there.
    func lookNearby() async {
        while !Task.isCancelled {
            for await all in network.look() {
                // One that crashed stays announced for two minutes. So each shows once it answers, which takes a moment,
                // and nothing below it moves for one that isn't there.
                announced = all
                for (one, check) in checks where !all.contains(one) {
                    check.cancel()
                    checks[one] = nil
                    answering.remove(one)
                }
                for one in all where checks[one] == nil { checks[one] = check(one) }
            }
            // Nobody knows by then whether they are still there.
            announced = []
            answering = []
            for check in checks.values { check.cancel() }
            checks = [:]
            // It broke off, such as after the phone slept.
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// What is announced doesn't change when its computer goes off, so each is asked again for as long as it is listed.
    /// One that was only slow, or started again, comes back.
    private func check(_ one: Nearby) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                let isGone = await network.at(one).isEmpty
                // By then it may be listed anew, and somebody else asks.
                guard !Task.isCancelled else { return }
                if isGone { answering.remove(one) } else { answering.insert(one) }
                try? await Task.sleep(for: every)
            }
        }
    }

    func choose(_ one: Nearby) {
        work(.looking) { [self] in
            guard let found = one.place(at: await network.at(one), before: known?.link), let address = try? Address(found.absoluteString), found.link?.at.isEmpty == false else {
                problem = String(localized: "That Fenir doesn’t answer any more. Is its computer still on?")
                return
            }
            // They chose this one, whichever it was before.
            try await look(for: address, nil)
        }
    }

    /// What the camera read.
    func take(_ scanned: String) {
        guard step == .place, busy == nil else { return }
        // Any code with an address in it would do for that, and nothing is asked because of one that is for something else.
        guard let address = try? Address(scanned), address.places.contains(where: { $0.link != nil }) || address.hasFenirsCode else { return problem = String(localized: "That code isn’t from Fenir.") }
        place = scanned
        find()
    }
    func cantScan() { problem = String(localized: "The camera can’t be used. You can allow it in the iPhone’s Settings, or type the address.") }

    /// Whether it is the one that this phone was at last.
    func knows(_ one: Nearby) -> Bool { known?.link?.key == one.key }

    private func look(for address: Address, _ known: URL?) async throws {
        let found: Address.Found?
        do { found = try await Address.find((known.map { [$0] } ?? []) + address.places.filter { $0 != known }, way: way, numbers: numbers, key: address.key, patience: patience) } catch {
            problem = String(localized: "Your Fenir is there, but the app can’t connect to it encrypted. Try again in a moment. If that doesn’t help, a firewall on its computer may hold it back.")
            return
        }
        guard let found else {
            problem = address.needsTailscale
                ? String(localized: "No Fenir answers there. Is its computer on, and is Tailscale on, there and on this phone?")
                : String(localized: "No Fenir answers there. Is its computer on, and is this phone in the same network? It may only answer at another address, such as its name in Tailscale.")
            return
        }
        if let was = known?.link, found.place.link?.key != was.key {
            // They were told, so the next time they look, it is their choice.
            self.known = nil
            problem = found.place.link == nil
                ? String(localized: "A Fenir answers there, but the app can’t tell whether it’s yours. Try again when yours is on. If you look again now, the app takes the one that answers.")
                : String(localized: "Another Fenir answers there than before. If you installed yours anew, look again. If you didn’t, don’t type your password.")
            return
        }
        // A password is only ever for the Fenir that it was typed for.
        if server != found.place { (password, newPassword, code) = ("", "", "") }
        server = found.place
        let shown = Self.shown(found.place)
        self.known = found.place.link == nil ? nil : found.place
        remember(found.place.absoluteString)
        if let code = address.code {
            self.code = code
            codeCame = true
            // The link has done its work, and holds a code that nobody has to see again.
            place = shown
            if !address.isStart { try await look() } else if found.isSetUp { (self.code, step) = ("", .signIn) } else { step = .yourself }
        } else {
            if found.place.link != nil { place = shown }
            step = found.isSetUp ? .signIn : .new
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

    /// Someone is at the computer where this Fenir runs, which shows the code.
    func useSetUpCode() {
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else { return problem = String(localized: "Type the code first.") }
        go(to: .yourself)
    }

    /// Whoever sets it up looks after it from then on.
    func setUp() {
        let name = self.name.trimmingCharacters(in: .whitespaces), chosen = newPassword
        guard !name.isEmpty else { return problem = String(localized: "Type your name first.") }
        guard isLongEnough() else { return }
        work(.checking) { [self] in
            guard let asker, let server else { return }
            let signed: Wire.SignedIn
            do { signed = try await asker.ask(Wire.SignedIn.self, "POST", "/v1/set-up", Who(name: name, code: code.trimmingCharacters(in: .whitespaces), password: chosen, device: device)) } catch let no as Refused where no.status == 403 {
                // It was the code, or someone else set it up meanwhile.
                let house = try? await asker.ask(Wire.House.self, "GET", "/v1/house")
                step = house?.setUp == true ? .signIn : .new
                throw no
            } catch is NoAnswer {
                password = chosen
                step = .signIn
                throw Refused(status: 0, why: String(localized: "No answer came, so it may be set up or not. Sign in to find out, or go back and look again."))
            }
            do { try await enter(signed, at: server) } catch {
                password = chosen
                step = .signIn
                throw Refused(status: 0, why: String(localized: "Your Fenir is set up, but this phone couldn’t finish signing in. Sign in with your password."))
            }
        }
    }

    private func isLongEnough() -> Bool {
        if newPassword.count >= Self.shortest { return true }
        problem = newPassword.isEmpty ? String(localized: "Choose a password first.") : String(localized: "Make it a little longer. A short sentence is easy to remember.")
        return false
    }

    func useCode() {
        codeCame = false
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else { return problem = String(localized: "Type the code first.") }
        work(.checking) { [self] in try await look() }
    }

    private func look() async throws {
        struct Found: Decodable { var name: String; var by: String? }
        guard let asker else { return }
        let code = self.code.trimmingCharacters(in: .whitespaces)
        do {
            let found = try await asker.ask(Found.self, "POST", "/v1/join/look", ["code": code])
            accepted = code
            name = found.name
            newPassword = ""
            step = .join(name: found.name, by: found.by)
        } catch let no as Refused where no.status == 403 {
            throw Refused(status: 403, why: codeCame ? String(localized: "This link doesn’t work any more. Ask whoever sent it for a new one.") : String(localized: "That code doesn’t work. A code works once, within an hour."))
        }
    }

    func join() {
        guard isLongEnough() else { return }
        work(.checking) { [self] in
            guard let asker, let server else { return }
            let chosen = newPassword, signed: Wire.SignedIn
            do { signed = try await asker.ask(Wire.SignedIn.self, "POST", "/v1/join", Who(code: accepted, password: chosen, device: device)) } catch is NoAnswer {
                // The code works once, so it may be used up. The password tells.
                password = chosen
                step = .signIn
                throw Refused(status: 0, why: String(localized: "No answer came, so your password may be saved or not. Sign in with it to find out."))
            }
            do { try await enter(signed, at: server) } catch {
                // The code is used up, and the password is saved.
                password = chosen
                step = .signIn
                throw Refused(status: 0, why: String(localized: "Your password is saved, but this phone couldn’t finish signing in. Sign in with it."))
            }
        }
    }

    private func enter(_ signed: Wire.SignedIn, at server: URL) async throws {
        let asker = Asker(way: way(server), secret: signed.secret)
        do {
            let me = try await asker.ask(Wire.Me.self, "GET", "/v1/me")
            if over { throw CancellationError() }
            try await done(me, server, signed.secret) { [self] in !over }
        } catch {
            // Nobody uses this session, so it doesn't stay in their list of devices.
            Task { _ = try? await asker.ask(Anything.self, "DELETE", "/v1/sign-in") }
            throw error is CancellationError ? NoAnswer() : error
        }
        (password, newPassword, code) = ("", "", "")
    }
}
