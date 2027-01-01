import Foundation
import Testing
@testable import Fenir

/// Files that go with a message, from the phone to the server.
@MainActor struct FilesTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let fenir = PretendFenir()
    private nonisolated static let bytes = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 17) })

    private func open(_ person: String = "ana") async -> (Live, Conversation, AppModel) {
        let fast = Live.Pace(connect: [.milliseconds(5)], send: [.milliseconds(5)], load: [.milliseconds(5)], quiet: .milliseconds(30), save: .milliseconds(5), draw: .milliseconds(1), words: .milliseconds(5))
        let live = Live(me: Wire.Me(person: person, name: person, role: "owner", session: "s"), asker: Asker(way: fenir, secret: "s", language: "en"), saves: Saves(person: person, in: folder, version: "1"), pace: fast)
        let conversation = Conversation(id: "c", bot: .sample("Kiko")), talk = Talk(conversation, live: live) {}
        conversation.talk = talk
        live.changed = { change in
            switch change {
            case .box: talk.showBox()
            case .messages, .line: talk.show(bot: conversation.bot)
            default: break
            }
        }
        live.begin()
        await until("the lists") { live.known.listed }
        talk.show(bot: conversation.bot)
        let model = AppModel(household: Household(person: Person(name: "", role: ""), conversations: [conversation]))
        model.went(to: "c")
        return (live, conversation, model)
    }

    private func pick(_ name: String, _ bytes: Data = Self.bytes) throws -> Picked {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try bytes.write(to: file)
        return Picked(file: file, name: name)
    }
    private func kept() -> [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).filter { $0.contains("given-") || $0.contains("shown-") || $0.contains("open-") } }
    private func mine(_ conversation: Conversation) -> Mine? {
        guard case .mine(let mine) = conversation.messages.last?.kind else { return nil }
        return mine
    }

    @Test(.shows("file.add")) func aFileGoesWithAMessageWholeAndOnce() async throws {
        let (live, conversation, model) = await open()
        let lost = Counter()
        fenir.fate = { method, path in path == "/v1/hearing" || method == "GET" ? .answers : [1, 4].contains(lost.next()) ? .loses : .answers }
        #expect(await conversation.attach([try pick("Lease.pdf")]).isEmpty)
        #expect(conversation.attached.map(\.name) == ["Lease.pdf"] && model.canSend)
        await until("it goes before anything is sent") { conversation.attached.first?.state == .there }
        #expect(fenir.arrived.isEmpty)
        model.write("What does it say?")
        model.send()
        #expect(conversation.attached.isEmpty && mine(conversation)?.files.map(\.name) == ["Lease.pdf"])
        await until("it is sent") { fenir.arrived.count == 1 && live.known.unsent.isEmpty && live.known.uploads.isEmpty }
        #expect(Array(fenir.files.values) == [Self.bytes])
        live.saveAndWait()
        #expect(kept().isEmpty, "the phone keeps nothing of what is there")
        live.end(forget: true)
    }

    /// It is sent at once, also when its files still need long or the app ends meanwhile.
    @Test(.shows("file.add")) func itSurvivesTheApp() async throws {
        var (live, conversation, model) = await open()
        fenir.online = false
        await until { live.line.told }
        _ = await conversation.attach([try pick("a.pdf"), try pick("b.pdf", Data([1, 2, 3]))])
        model.send()
        #expect(live.known.unsent.first?.text == "" && mine(conversation)?.files.count == 2)
        _ = await conversation.attach([try pick("c.txt", Data([4]))])
        live.saveAndWait()
        live.end(forget: false)
        fenir.online = true
        (live, conversation, model) = await open()
        await until("it goes by itself") { live.known.unsent.isEmpty && fenir.files.count == 3 && fenir.files.values.contains(Self.bytes) }
        #expect(fenir.arrived.count == 1)
        #expect(conversation.attached.map(\.name) == ["c.txt"], "what wasn't sent still waits in the box")
        live.end(forget: true)
    }

    @Test func whatTheServerDoesntTakeStaysAndSaysWhy() async throws {
        let (live, conversation, model) = await open()
        fenir.fate = { method, path in method == "POST" && path == "/v1/files" ? .no(400, "This file is too large.") : .answers }
        _ = await conversation.attach([try pick("Film.iso")])
        await until("it says why") { conversation.attached.first?.state == .failed("This file is too large.") }
        #expect(!model.canSend)
        model.write("Hello")
        model.send()
        await until { fenir.arrived.count == 1 }
        #expect(mine(conversation)?.files.isEmpty == true && conversation.attached.count == 1)
        conversation.detach(try #require(conversation.attached.first?.id))
        #expect(conversation.attached.isEmpty)
        live.saveAndWait()
        #expect(kept().isEmpty)
        live.end(forget: true)
    }

    @Test func takenOutIsGoneThereToo() async throws {
        let (live, conversation, _) = await open()
        _ = await conversation.attach([try pick("a.pdf")])
        await until { conversation.attached.first?.state == .there }
        conversation.detach(try #require(conversation.attached.first?.id))
        await until("the server lets go of it") { fenir.files.isEmpty }
        live.end(forget: true)
    }

    /// A message that was taken back has its files again.
    @Test func takenBackItHasItsFiles() async throws {
        let (live, conversation, model) = await open()
        fenir.online = false
        await until { live.line.told }
        _ = await conversation.attach([try pick("a.pdf")])
        model.write("Look")
        model.send()
        #expect(conversation.takeBack(try #require(conversation.messages.last?.id)) == "Look")
        #expect(conversation.attached.map(\.name) == ["a.pdf"] && conversation.messages.isEmpty)
        live.end(forget: true)
    }

    /// Ben, on the same phone, never gets to see or send what Ana picked.
    @Test(.shows("household.isolation")) func nothingOfItReachesAnyoneElse() async throws {
        let (live, conversation, _) = await open()
        fenir.online = false
        _ = await conversation.attach([try pick("Ana's.pdf")])
        let file = Attached(id: "x", name: "../../Ana's.pdf")
        fenir.online = true
        let opened = try await conversation.whole(file)
        #expect(opened.path.hasPrefix(folder.path + "/") && !opened.pathComponents.contains(".."))
        live.saveAndWait()
        live.end(forget: false)
        let (other, theirs, _) = await open("ben")
        #expect(theirs.attached.isEmpty && other.known.uploads.isEmpty)
        other.end(forget: false)
        await Saves.keepOnly("ben", in: folder)
        await until("nothing of it is left") { !kept().contains { $0.contains("given-") || $0.contains("open-") } }
        other.end(forget: true)
    }

    @Test func whatCouldActIsOnlyGivenOn() {
        #expect(Attached(id: "a", name: "Plan.pdf").canBeLookedAt)
        #expect(!Attached(id: "a", name: "Page.HTML").canBeLookedAt && !Attached(id: "a", name: "x.svg").canBeLookedAt)
    }

    /// After a sign-out that nobody here asked for.
    @Test(.shows("account.end-session")) func onlyWhatThisPhoneAloneHasStays() async throws {
        let all = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: all) }
        func put(_ name: String, _ data: Data = Data("x".utf8), of person: String) throws {
            try FileManager.default.createDirectory(at: all.appending(path: person), withIntermediateDirectories: true)
            try data.write(to: all.appending(path: person).appending(path: name))
        }
        var photo = Upload(id: "small", chat: "c", size: 1)
        photo.smallOf = "photo"
        for name in ["head.json", "chat-c.json", "picture-p", "shown-70686f746f", "shown-old", "given-70686f746f", "said-v.aac"] { try put(name, of: "writes") }
        try put("unsent.json", JSONEncoder().encode(Outbox(unsent: [], uploads: [photo])), of: "writes")
        for name in ["head.json", "shown-old"] { try put(name, of: "done") }
        try put("unsent.json", JSONEncoder().encode(Outbox()), of: "done")
        for name in ["head.json", "said-v.json", "said-v.aac"] { try put(name, of: "spoke") }
        Saves.keepUnsent(in: all)
        func left(_ person: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: all.appending(path: person).path)) ?? []).sorted() }
        await until("the rest is gone") { left("spoke").count == 2 && left("writes").count == 4 && left("done").isEmpty }
        #expect(left("writes") == ["given-70686f746f", "said-v.aac", "shown-70686f746f", "unsent.json"])
        #expect(left("done").isEmpty)
        #expect(left("spoke") == ["said-v.aac", "said-v.json"])
    }
}
