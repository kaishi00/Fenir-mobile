import Foundation
import Network

/// Who is signed in on this phone. Everything of a person hangs on this, so that all of it goes when they do.
@MainActor final class Session {
    /// Who it is, beside what the keychain has. `device` says that both are of the same sign-in.
    private struct Signed: Codable { var device: String; var me: Wire.Me }

    private(set) var feed: Feed?
    /// Somebody came or went.
    var changed: () -> Void = {}
    /// What the first page tells whoever comes next.
    private(set) var told: String?

    private let folder: URL
    private let binding: () -> PhoneBinding?
    private let bind: (URL, String) throws -> Void
    private let unbind: () throws -> Void
    private let way: @Sendable (URL) -> any Way
    private var secret: String?
    /// How often this phone was signed out.
    private var outs = 0
    /// Other words for who is signing in already. Their screen stays as it is.
    var toldMore: (String) -> Void = { _ in }
    private let network = NWPathMonitor()
    /// The phone is on another network.
    var moved: () -> Void = {}
    /// The server said how it is reached from elsewhere.
    var learned: (Wire.Away, URL) -> Void = { _, _ in }
    /// What it said last.
    var lastSaid: (URL) -> Learned? = { _ in nil }
    private var server: URL?

    /// Tests bring their own keychain and folder.
    init(folder: URL = .applicationSupportDirectory, way: @escaping @Sendable (URL) -> any Way = { AddressWay($0) },
         binding: @escaping () -> PhoneBinding? = Keychain.binding,
         bind: @escaping (URL, String) throws -> Void = { try Notices.shared.signedIn(server: $0, secret: $1) },
         unbind: @escaping () throws -> Void = { try Notices.shared.signedOut() }) {
        self.folder = folder
        self.way = way
        self.binding = binding
        self.bind = bind
        self.unbind = unbind
    }

    private var people: URL { folder.appending(path: "people", directoryHint: .isDirectory) }
    private var file: URL { folder.appending(path: "me.json") }

    /// As the app starts.
    func open() {
        if let binding = binding(), let data = try? Data(contentsOf: file), let signed = try? JSONDecoder().decode(Signed.self, from: data), signed.device == binding.device {
            begin(signed.me, server: binding.server, secret: binding.secret, saves: Saves(person: signed.me.person, in: people))
            Saves.keepOnly(signed.me.person, in: people) {}
        } else {
            // What is left of a sign-in or sign-out that was cut off belongs to nobody.
            try? unbind()
            forget()
        }
        network.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                self?.moved()
                self?.feed?.live.nudge()
                self?.learn()
            }
        }
        network.start(queue: .global(qos: .utility))
    }

    /// Someone signed in, and the server said who they are. `isWanted`: whether the page they did it on is still there.
    func signedIn(_ me: Wire.Me, server: URL, secret: String, isWanted: @MainActor () -> Bool) async throws {
        end()
        // Before anything of the next person is there, nothing of anyone else is. What they wrote here themselves and
        // Fenir never got goes out now. The ID is random, so it is them at whatever address their Fenir has by now.
        await Saves.keepOnly(me.person, in: people)
        let saves = Saves(person: me.person, in: people), known = await saves.readLater()
        // Another page took its place meanwhile, and maybe someone else is signing in there.
        guard isWanted(), feed == nil else { throw CancellationError() }
        do {
            try bind(server, secret)
            guard let device = binding()?.device else { throw CocoaError(.fileWriteUnknown) }
            try write(Signed(device: device, me: me), to: file)
        } catch {
            try? unbind()
            forget()
            throw error
        }
        told = nil
        begin(me, server: server, secret: secret, saves: saves, known: known)
        changed()
    }

    private func write(_ what: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var how: Data.WritingOptions = .atomic
        #if os(iOS)
        how.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(what).write(to: file, options: how)
    }

    private func begin(_ me: Wire.Me, server: URL, secret: String, saves: Saves, known: Known? = nil) {
        self.secret = secret
        let live = Live(me: me, asker: Asker(way: way(server), secret: secret), saves: saves, known: known)
        let feed = Feed(live: live, address: server) { [lastSaid] in lastSaid(server) }
        live.signedOut = { [weak self] in self?.ended() }
        feed.household.signOut = { [weak self] in self?.signOut(server: server) }
        self.feed = feed
        live.begin()
        self.server = server
        learn()
    }

    /// The owner can change how Fenir is reached at any time, and the phone may leave the house right after.
    func learn() {
        guard feed != nil, let server, server.link != nil, let secret else { return }
        let asker = Asker(way: way(server).surest, secret: secret)
        Task {
            // Someone else may be signed in by then, and what was said to the one before isn't for them.
            guard let said = try? await asker.ask(Wire.Away.self, "GET", "/v1/away"), self.secret == secret, self.server == server else { return }
            learned(said, server)
        }
    }

    /// The person leaves. Here all is gone at once, whether or not the server can be told.
    func signOut(server: URL) {
        guard feed != nil, let secret else { return }
        leave()
        told = nil
        outs += 1
        let mine = outs
        changed()
        let asker = Asker(way: way(server), secret: secret)
        Task {
            do { _ = try await asker.ask(Anything.self, "DELETE", "/v1/sign-in", within: 20) } catch let no as Refused where no.status == 401 {} catch {
                tell(String(localized: "You’re signed out on this phone. Fenir couldn’t be told, so its list of devices still has it. You can take it off there."), after: mine)
            }
        }
    }

    /// The server says that this phone isn't signed in any more: on another device, or with a new password.
    private func ended() {
        guard let feed else { return }
        let waits = feed.household.unsent() > 0
        feed.end(keeps: true)
        outs += 1
        let mine = outs
        feed.live.end(forget: false) { kept in
            guard waits, !kept else { return }
            Task { @MainActor [weak self] in
                self?.tell(String(localized: "This phone was signed out. Your chats are safe in Fenir. What you wrote last wasn’t sent, and couldn’t be saved on this phone."), after: mine)
            }
        }
        self.feed = nil
        secret = nil
        try? unbind()
        forget()
        told = waits ? String(localized: "This phone was signed out. Your chats are safe in Fenir. What you wrote last wasn’t sent yet: it goes out when you sign in here again, and is deleted if someone else does.")
            : String(localized: "This phone was signed out. Your chats are safe in Fenir.")
        changed()
    }

    /// What came out after the phone was signed out. Whoever is signing in by then keeps their page.
    private func tell(_ words: String, after out: Int) {
        guard feed == nil, outs == out else { return }
        told = words
        toldMore(words)
    }

    private func leave() {
        end()
        try? unbind() // without the file, the next start tries again
        forget()
    }

    private func end() {
        feed?.end(keeps: false)
        feed?.live.end(forget: true)
        feed = nil
        secret = nil
    }

    private func forget() {
        try? FileManager.default.removeItem(at: file)
        Saves.keepUnsent(in: people)
    }
}
