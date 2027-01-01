import Foundation

/// A message that the server may not have yet. Only this phone has it, so it is saved at once.
struct Unsent: Codable, Equatable, Identifiable, Sendable {
    enum How: String, Codable, Sendable {
        /// Not on its way, so it surely isn't there.
        case waiting
        case sending
        /// It went, and no answer came.
        case unsure
        /// The server said no.
        case refused
    }
    var id: String
    var chat: String
    var text: String
    var created: Int
    var how = How.waiting
    var why: String?
    /// The answer that it ends. Without one, a bot at work reads it at its next step.
    var interrupts: String?
}

/// An answer that was read here and that the server may not know of yet.
struct Read: Codable, Equatable, Sendable {
    var message: String
    var created: Int
}

/// Everything that is known of one person, and up to when.
struct Known: Equatable, Sendable {
    var state = ServerState()
    /// What the lists and messages are up to date with. They are only ever saved together.
    var place: String?
    /// Whether the lists have come since the last time that everything had to be loaded.
    var listed = false
    /// What to ask for to get more sessions. Nil: these are all.
    var next: String?
    /// For each chat whose messages were loaded: the one to ask before for older ones, "" if these are all.
    var older: [String: String] = [:]
    var unsent: [Unsent] = []
    var reads: [String: Read] = [:]
}

/// The copy of one person's chats on this phone. It opens the app, whatever the connection is like. Each person has a
/// folder of their own, which goes when they sign out.
final class Saves: Sendable {
    private struct Head: Codable {
        var version: String
        var state: ServerState.Head
        var place: String?
        var listed: Bool
        var next: String?
        var older: [String: String]
        var reads: [String: Read]
    }

    let folder: URL
    private let version: String
    /// One after the other, in the order in which it was asked for. One for everybody, so that whoever comes next finds
    /// what was left of the one before as it is to be.
    private static let line = DispatchQueue(label: "fenir.saves", qos: .utility)
    private var line: DispatchQueue { Self.line }

    /// Where the folders of all people are.
    static let all = URL.applicationSupportDirectory.appending(path: "people", directoryHint: .isDirectory)

    /// `version`: of the app. Another one may have left out what it didn't know.
    init(person: String, in all: URL = Saves.all, version: String = Saves.appVersion) {
        folder = all.appending(path: Self.name(person), directoryHint: .isDirectory)
        self.version = version
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") \(info?["CFBundleVersion"] as? String ?? "")"
    }

    /// An ID from the server never becomes a path as it is.
    private static func name(_ id: String) -> String { Data(id.utf8).map { String(format: "%02x", $0) }.joined() }
    private static func id(_ name: Substring) -> String? {
        var bytes: [UInt8] = [], rest = name
        while !rest.isEmpty {
            guard let byte = UInt8(rest.prefix(2), radix: 16), rest.count >= 2 else { return nil }
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// What the first screen needs: everything but the messages of chats that aren't a bot's own. Nothing if there is none
    /// or it can't be read. The server has everything but what wasn't sent.
    func read() -> Known { line.sync { first() } }
    /// The same while somebody signs in, whose screen doesn't stand still for it.
    func readLater() async -> Known {
        await withCheckedContinuation { done in line.async { done.resume(returning: self.first()) } }
    }
    private func first() -> Known {
        var known = Known()
        if var unsent: [Unsent] = get("unsent") {
            // It was on its way when the app ended, and nobody heard what became of it.
            for at in unsent.indices where unsent[at].how == .sending { unsent[at].how = .unsure }
            known.unsent = unsent
        }
        guard let head: Head = get("head") else { return known }
        var messages: [String: [Wire.Message]] = [:]
        for chat in head.state.chats.values where chat.kind == .botChat { messages[chat.id] = get("chat-\(Self.name(chat.id))") }
        known.state = ServerState(head.state, messages: messages)
        (known.place, known.listed, known.next, known.older, known.reads) = (head.place, head.listed, head.next, head.older, head.reads)
        if head.version != version {
            known.state.makeOldest()
            known.listed = false
        }
        return known
    }

    /// The messages that `read` left out. There can be many, so this takes its time.
    func readRest(of known: Known) async -> Known {
        await withCheckedContinuation { done in
            line.async { [self] in
                var known = known, messages: [String: [Wire.Message]] = [:]
                for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasPrefix("chat-") && file.hasSuffix(".json") {
                    guard let chat = Self.id(file.dropFirst(5).dropLast(5)), known.state.messages[chat] == nil, let all: [Wire.Message] = get(String(file.dropLast(5))) else { continue }
                    messages[chat] = all
                }
                known.state.add(messages, oldest: (get("head") as Head?)?.version != version)
                known.older = known.older.filter { known.state.messages[$0.key] != nil }
                done.resume(returning: known)
            }
        }
    }

    /// `changed`: the chats whose messages did. Those that aren't known any more go.
    func write(_ known: Known, changed: Set<String>, then failed: @escaping @Sendable () -> Void = {}) {
        line.async { [self] in
            do {
                try makeFolder()
                // First the messages: if the phone stops here, the place is the old one, and what is newer does no harm.
                for chat in changed { if let all = known.state.messages[chat] { try put(all, "chat-\(Self.name(chat))") } }
                try put(Head(version: version, state: known.state.head, place: known.place, listed: known.listed, next: known.next, older: known.older, reads: known.reads), "head")
                for chat in changed where known.state.messages[chat] == nil { try? FileManager.default.removeItem(at: file("chat-\(Self.name(chat))")) }
            } catch { failed() }
        }
    }

    func write(unsent: [Unsent], then done: @escaping @Sendable (_ kept: Bool) -> Void = { _ in }) {
        line.async { [self] in
            do {
                try makeFolder()
                try put(unsent, "unsent")
                done(true)
            } catch { done(false) }
        }
    }

    func picture(_ id: String) async -> Data? {
        await withCheckedContinuation { done in line.async { done.resume(returning: try? Data(contentsOf: self.file("picture-\(Self.name(id))"))) } }
    }
    func write(picture id: String, _ data: Data) {
        line.async {
            try? self.makeFolder()
            try? self.put(data, as: "picture-\(Self.name(id))")
        }
    }
    func keepPictures(_ ids: Set<String>) {
        let names = Set(ids.map { "picture-\(Self.name($0))" })
        line.async {
            for file in (try? FileManager.default.contentsOfDirectory(at: self.folder, includingPropertiesForKeys: nil)) ?? [] where file.lastPathComponent.hasPrefix("picture-") && !names.contains(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Nothing of this person stays. What was asked for before is done by then, so none of it comes back.
    func clear() { line.sync { Self.putAway(folder, in: folder.deletingLastPathComponent()) } }

    /// Nobody is signed in. What only this phone has stays for when whoever wrote it is back, where nobody sees it, and
    /// nothing else. Nothing waits for this.
    static func keepUnsent(in all: URL = Saves.all) {
        line.async {
            let mine = turn(all)
            for folder in folders(all) {
                // Only what surely has nothing unsent goes. Where that can't be read, all stays for the next start.
                guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path).map({ folder.appending(path: $0) }) else { continue }
                if let outbox = files.first(where: { $0.lastPathComponent == "unsent.json" }), (try? Data(contentsOf: outbox)).flatMap({ try? JSONDecoder().decode([Unsent].self, from: $0) })?.isEmpty != true {
                    sweep(files.filter { $0 != outbox }[...], of: all, mine)
                } else { putAway(folder, in: all) }
            }
        }
    }

    /// A few at a time, so that whoever signs in meanwhile doesn't wait for it. From then on it is theirs, and this ends.
    private static func sweep(_ files: ArraySlice<URL>, of all: URL, _ mine: Int) {
        guard turns[all.path] == mine, !files.isEmpty else { return }
        for file in files.prefix(20) { try? FileManager.default.removeItem(at: file) }
        line.async { sweep(files.dropFirst(20), of: all, mine) }
    }
    /// Only on the line. Counts for each place who began a sweep there, or ended it.
    nonisolated(unsafe) private static var turns: [String: Int] = [:]
    private static func turn(_ all: URL) -> Int {
        turns[all.path, default: 0] += 1
        return turns[all.path]!
    }

    private static func contents(_ folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
    /// Everybody's, without what was put away.
    private static func folders(_ all: URL) -> [URL] {
        let all = contents(all), gone = all.filter { $0.lastPathComponent.hasPrefix(Self.gone) }
        if !gone.isEmpty { bin.async { for folder in gone { try? FileManager.default.removeItem(at: folder) } } }
        return all.filter { !gone.contains($0) }
    }
    /// Nobody's any more at once. Removing all of it can take long, and is finished at the next start if the app ends.
    private static func putAway(_ folder: URL, in all: URL) {
        let to = all.appending(path: gone + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: folder, to: to)
            bin.async { try? FileManager.default.removeItem(at: to) }
        } catch { try? FileManager.default.removeItem(at: folder) }
    }
    private static let gone = "gone-", bin = DispatchQueue(label: "fenir.saves.bin", qos: .utility)

    /// Waits until all is written, for when the app leaves the screen.
    func finish() { line.sync {} }

    /// What is left of anyone else goes. Nobody's screen stands still for it.
    static func keepOnly(_ person: String, in all: URL = Saves.all, then done: @escaping @Sendable () -> Void = {}) {
        line.async {
            _ = turn(all)
            for folder in folders(all) where folder.lastPathComponent != name(person) { putAway(folder, in: all) }
            done()
        }
    }
    static func keepOnly(_ person: String, in all: URL = Saves.all) async {
        await withCheckedContinuation { done in keepOnly(person, in: all) { done.resume() } }
    }

    private func file(_ name: String) -> URL { folder.appending(path: name.hasPrefix("picture-") ? name : "\(name).json") }
    private func get<T: Decodable>(_ name: String) -> T? { (try? Data(contentsOf: file(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func put(_ value: some Encodable, _ name: String) throws { try put(JSONEncoder().encode(value), as: name) }
    private func put(_ data: Data, as name: String) throws {
        var how: Data.WritingOptions = .atomic
        #if os(iOS)
        how.insert(.completeFileProtectionUntilFirstUserAuthentication) // the app can be started in the background while the phone is locked
        #endif
        try data.write(to: file(name), options: how)
    }
    private func makeFolder() throws {
        if FileManager.default.fileExists(atPath: folder.path) { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        // The server has it, and a backup would bring it to a phone where nobody is signed in.
        var all = folder.deletingLastPathComponent(), values = URLResourceValues()
        values.isExcludedFromBackup = true
        try all.setResourceValues(values)
        #endif
    }
}
