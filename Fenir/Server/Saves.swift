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
    /// It waits until the bot is done.
    var queues: Bool?
    /// What was spoken for it. Its bytes can go after the message.
    var spoken: Spoken?
    /// What goes with it, in order. Their bytes can come later too.
    var files: [Attached.ID]?
}

/// A file on its way to the server. Its bytes stay on this phone until they are all there.
struct Upload: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var chat: String
    /// As the server was told first. It takes no other for the same file.
    var name = String(localized: "Voice message") + ".aac"
    var size: Int
    var has = 0
    /// Its words go into the message box, and it isn't sent.
    var writes = false
    /// Something the person picked. Without this it is what they said.
    var picked: Picked?
    /// The picture that this is the small copy of.
    var smallOf: String?

    struct Picked: Codable, Equatable, Sendable {
        /// It is in the message box, and goes with the next message.
        var inBox = true
        var wide: Int?, high: Int?
        /// The server doesn't take it.
        var problem: String?
    }
}

/// What only this phone has. It is saved together, so that a message and its recording are never apart.
struct Outbox: Codable, Equatable, Sendable {
    var unsent: [Unsent] = []
    var uploads: [Upload] = []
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
    var uploads: [Upload] = []
    var reads: [String: Read] = [:]
    /// Whether what is said gets written out on this Fenir. Nil until it has said so.
    var hears: Bool?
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
        var hears: Bool?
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
        if var outbox: Outbox = get("unsent") {
            // It was on its way when the app ended, and nobody heard what became of it.
            for at in outbox.unsent.indices where outbox.unsent[at].how == .sending { outbox.unsent[at].how = .unsure }
            (known.unsent, known.uploads) = (outbox.unsent, outbox.uploads)
        }
        guard let head: Head = get("head") else { return known }
        var messages: [String: [Wire.Message]] = [:]
        for chat in head.state.chats.values where chat.kind == .botChat { messages[chat.id] = get("chat-\(Self.name(chat.id))") }
        known.state = ServerState(head.state, messages: messages)
        (known.place, known.listed, known.next, known.older, known.reads) = (head.place, head.listed, head.next, head.older, head.reads)
        known.hears = head.hears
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
                try put(Head(version: version, state: known.state.head, place: known.place, listed: known.listed, next: known.next, older: known.older, reads: known.reads, hears: known.hears), "head")
                for chat in changed where known.state.messages[chat] == nil { try? FileManager.default.removeItem(at: file("chat-\(Self.name(chat))")) }
            } catch { failed() }
        }
    }

    func write(_ outbox: Outbox, then done: @escaping @Sendable (_ kept: Bool) -> Void = { _ in }) {
        line.async { [self] in
            do {
                try makeFolder()
                try put(outbox, "unsent")
                done(true)
            } catch { done(false) }
        }
    }

    // MARK: Lists that are asked for as a whole

    func read<T: Decodable>(list: String) -> T? { line.sync { get("list-\(list)") } }
    func write(_ value: some Encodable & Sendable, list: String) {
        line.async { [self] in
            try? makeFolder()
            try? put(value, "list-\(list)")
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

    // MARK: What was said

    /// Where its sound is. It can be played from any moment on, so nothing of it is lost if the app breaks off.
    func sound(_ id: String) -> URL { folder.appending(path: "said-\(Self.name(id)).aac") }

    /// Before anything of it is there, so that it is found again.
    func write(_ spoken: Spoken) throws {
        try line.sync {
            try makeFolder()
            try put(spoken, "said-\(Self.name(spoken.id))")
        }
    }

    /// What nobody has decided about yet. The oldest first.
    func spoken() -> [Spoken] {
        line.sync {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0.hasPrefix("said-") && $0.hasSuffix(".json") }
                .compactMap { get(String($0.dropLast(5))) as Spoken? }
                .sorted { $0.started < $1.started }
        }
    }

    /// Someone has, and it goes with the outbox from now on. Where that couldn't be saved, as on a full disk, this stays,
    /// so that the phone finds it again whenever the app ends.
    func took(spoken id: String) {
        line.async { [self] in
            guard let outbox: Outbox = get("unsent"), outbox.uploads.contains(where: { $0.id == id }) else { return }
            try? FileManager.default.removeItem(at: file("said-\(Self.name(id))"))
        }
    }

    /// Someone threw it away, or it is where it was to go. `sound`: that goes too.
    func forget(spoken id: String, sound: Bool) {
        line.async { [self] in
            try? FileManager.default.removeItem(at: file("said-\(Self.name(id))"))
            if sound { try? FileManager.default.removeItem(at: self.sound(id)) }
        }
    }

    /// The same sound under another name, as something that nobody has decided about.
    func again(_ id: String, as spoken: Spoken) -> Bool {
        line.sync {
            do {
                try put(spoken, "said-\(Self.name(spoken.id))")
                try FileManager.default.moveItem(at: sound(id), to: sound(spoken.id))
                return true
            } catch {
                try? FileManager.default.removeItem(at: file("said-\(Self.name(spoken.id))"))
                return false
            }
        }
    }

    // MARK: Files

    /// Where one of an upload is. The small copy of a picture is also what this phone shows, so it stays.
    private func place(_ upload: Upload) -> URL {
        if let picture = upload.smallOf { return file("shown-\(Self.name(picture))") }
        return upload.picked == nil ? sound(upload.id) : file("given-\(Self.name(upload.id))")
    }
    func bytes(of upload: Upload, from: Int, most: Int) async -> Data? {
        await withCheckedContinuation { done in
            line.async { [self] in
                guard let file = try? FileHandle(forReadingFrom: place(upload)) else { return done.resume(returning: nil) }
                defer { try? file.close() }
                done.resume(returning: (try? file.seek(toOffset: UInt64(from))).flatMap { try? file.read(upToCount: most) })
            }
        }
    }

    /// Takes a file in, and makes the small copy if it is a picture. Gives its size and the copy's. Nil if it can't be read or saved.
    func take(_ file: URL, as id: String) async -> (size: Int, copy: (size: Int, wide: Int, high: Int)?)? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let copy = SmallCopy.of(file)
                line.async { [self] in
                    let to = self.file("given-\(Self.name(id))")
                    do {
                        try makeFolder()
                        try FileManager.default.moveItem(at: file, to: to)
                        #if os(iOS)
                        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: to.path)
                        #endif
                        if let copy { try put(copy.data, as: "shown-\(Self.name(id))") }
                        let size = (try FileManager.default.attributesOfItem(atPath: to.path)[.size] as? Int) ?? 0
                        done.resume(returning: (size, copy.map { ($0.data.count, $0.wide, $0.high) }))
                    } catch {
                        try? FileManager.default.removeItem(at: to)
                        done.resume(returning: nil)
                    }
                }
            }
        }
    }

    /// `shown`: also what this phone shows of it.
    func forget(given id: String, shown: Bool) {
        line.async { [self] in
            try? FileManager.default.removeItem(at: file("given-\(Self.name(id))"))
            if shown { try? FileManager.default.removeItem(at: file("shown-\(Self.name(id))")) }
        }
    }

    func shown(_ id: String) async -> Data? {
        await withCheckedContinuation { done in line.async { done.resume(returning: try? Data(contentsOf: self.file("shown-\(Self.name(id))"))) } }
    }
    func write(shown id: String, _ data: Data) {
        line.async {
            try? self.makeFolder()
            try? self.put(data, as: "shown-\(Self.name(id))")
        }
    }

    /// Where a whole file goes while the person looks at it or gives it on. It has its own name there.
    func placeToOpen(_ id: String, name: String) throws -> URL {
        try line.sync {
            try makeFolder()
            let folder = folder.appending(path: "open-\(Self.name(id))", directoryHint: .isDirectory)
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A name from elsewhere never leads out of it.
            let safe = name.replacing("/", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines).union(.controlCharacters))
            return folder.appending(path: safe.isEmpty ? "file" : String(safe.suffix(120)))
        }
    }

    /// What was opened, what nothing in the outbox has, and pictures that nobody has looked at for a month. They come again when they are needed.
    func tidy(_ outbox: Outbox) {
        let given = Set(outbox.uploads.map { "given-\(Self.name($0.id))" }), copies = Set(outbox.uploads.compactMap(\.smallOf).map { "shown-\(Self.name($0))" })
        line.async { [self] in
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                let name = file.lastPathComponent
                let old = { ((try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) < Date.now.addingTimeInterval(-30 * 24 * 3600) }
                if name.hasPrefix("open-") || name.hasPrefix("given-") && !given.contains(name) || name.hasPrefix("shown-") && !copies.contains(name) && old() { try? FileManager.default.removeItem(at: file) }
            }
        }
    }

    func size(of id: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: sound(id).path))?[.size] as? Int) ?? 0 }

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
                let outbox = files.first { $0.lastPathComponent == "unsent.json" }, read = outbox.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Outbox.self, from: $0) }
                let waits = outbox != nil && read != Outbox(), copies = read.map { Set($0.uploads.compactMap(\.smallOf).map { "shown-\(name($0))" }) }
                let goes = files.filter { file in
                    let name = file.lastPathComponent
                    return !(name.hasPrefix("said-") || waits && (name == "unsent.json" || name.hasPrefix("given-") || copies?.contains(name) ?? name.hasPrefix("shown-")))
                }
                if goes.count == files.count { putAway(folder, in: all) } else { sweep(goes[...], of: all, mine) }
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

    private func file(_ name: String) -> URL { folder.appending(path: ["picture-", "shown-", "given-"].contains(where: name.hasPrefix) ? name : "\(name).json") }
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
