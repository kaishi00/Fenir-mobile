import Foundation
import Testing
@testable import Fenir

/// A microphone that has heard something by the time it is asked. What it heard is a file, as the real one's is.
@MainActor private final class Hears: Microphone {
    let live: Live
    var isAllowed: Bool? = true
    private var taken: Set<String> = []
    /// How much there is as soon as it listens.
    enum Much { case enough, little, nothing, refused }
    var much = Much.enough
    /// The system ended it, and nobody has heard of that yet.
    var isCut = false
    init(_ live: Live) { self.live = live }

    func ask() async -> Bool { true }
    func record(for chat: String) -> any Recording {
        let spoken = Spoken(id: Live.newID(), chat: chat, started: Live.now())
        taken.insert(spoken.id)
        say(spoken)
        let sound = Sound(spoken, live.recordings, much) {}
        sound.cut = { [weak self] in self?.isCut == true }
        sound.undecided = { [weak self] in self?.taken.remove(spoken.id) }
        return sound
    }
    func say(_ spoken: Spoken) {
        try! live.recordings.write(spoken)
        try! SpokenTests.sound.write(to: live.recordings.sound(spoken.id))
    }
    func left() -> [(spoken: Spoken, recording: any Recording)] {
        live.leftSpoken().filter { !taken.contains($0.id) }.map { spoken in (spoken, Sound(spoken, live.recordings, .enough) { [weak self] in self?.taken.insert(spoken.id) }) }
    }

    private final class Sound: Recording {
        let heard: AsyncStream<Caught>, much: Much
        let isSound = true
        let spoken: Spoken, saves: Saves, decided: () -> Void
        init(_ spoken: Spoken, _ saves: Saves, _ much: Much, _ decided: @escaping () -> Void) {
            (self.spoken, self.saves, self.much, self.decided) = (spoken, saves, much, decided)
            heard = AsyncStream {
                $0.yield(.loud(0.5))
                if much == .enough { $0.yield(.something) }
                if much == .nothing { $0.yield(.cut) }
                if much == .refused { $0.yield(.failed(-50)) }
            }
        }
        func end() async -> Spoken? {
            decided()
            let isThere = much != .nothing && much != .refused
            if !isThere { drop() }
            return isThere ? spoken : nil
        }
        var cut: () -> Bool = { false }, undecided: () -> Void = {}
        var wasCut: Bool { cut() }
        func keep() { undecided() }
        func drop() { decided(); saves.forget(spoken: spoken.id, sound: true) }
    }
}

/// What is said to a bot, from the microphone to the server.
@MainActor struct SpokenTests {
    nonisolated static let sound = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let fenir = PretendFenir()
    private let stage = FakeStage()

    private func open(_ person: String = "ana") async -> (Live, Conversation, AppModel) {
        let fast = Live.Pace(connect: [.milliseconds(5)], send: [.milliseconds(5)], load: [.milliseconds(5)], quiet: .milliseconds(30), save: .milliseconds(5), draw: .milliseconds(1), words: .milliseconds(5))
        let live = Live(me: Wire.Me(person: person, name: person, role: "owner", session: "s"), asker: Asker(way: fenir, secret: "s", language: "en"), saves: Saves(person: person, in: folder, version: "1"), pace: fast)
        live.begin()
        await until("the lists") { live.known.listed }
        return with(live)
    }

    private func with(_ live: Live) -> (Live, Conversation, AppModel) {
        let conversation = Conversation(id: "c", bot: .sample("Kiko")), household = Household(person: Person(name: "", role: ""), conversations: [conversation], microphone: Hears(live))
        conversation.talk = Talk(conversation, live: live) {}
        live.changed = { change in
            if case .wrote(let words, let chat) = change { household.wrote(words, chat) }
            if case .notWritten(let why, _) = change { household.tell(why); household.conversationsChanged() }
        }
        let model = AppModel(household: household)
        (stage.model, model.stage) = (model, stage)
        return (live, conversation, model)
    }

    private func files() -> [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).filter { $0.contains("said-") } }

    @Test(.shows("chat.voice")) func whatIsSaidArrivesWholeAndOnce() async {
        let (live, _, model) = await open()
        let lost = Counter()
        // Some of it doesn't get there, and some answers get lost on the way back.
        fenir.fate = { method, path in path == "/v1/hearing" || method == "GET" ? .answers : [1, 4].contains(lost.next()) ? .loses : lost.next() == 7 ? .never : .answers }
        let finger = model.held("c")
        await until { model.dictation?.hasSomething == true }
        model.lifted(finger)
        #expect(model.dictation == nil && model.current == "c")
        await until("it is sent") { fenir.arrived.count == 1 && live.known.unsent.isEmpty && live.known.uploads.isEmpty }
        #expect(Array(fenir.files.values) == [Self.sound])
        #expect(fenir.arrived.count == 1)
        live.saveAndWait()
        #expect(files().isEmpty, "the phone keeps nothing of what is there")
        live.end(forget: true)
    }

    @Test(.shows("chat.voice")) func withoutAConnectionItWaitsAndSurvivesTheApp() async {
        var (live, conversation, model) = await open()
        fenir.online = false
        await until { live.line.told }
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        model.sendDictation()
        await until { live.known.unsent.count == 1 }
        #expect(live.leftSpoken().isEmpty)
        #expect(conversation.messages.isEmpty || conversation.messages.count == 1)
        live.saveAndWait()
        live.end(forget: false)
        fenir.online = true
        (live, conversation, model) = await open()
        #expect(model.dictation == nil, "it was sent, so nobody is asked again")
        await until("it goes by itself") { live.known.unsent.isEmpty && live.known.uploads.isEmpty }
        #expect(Array(fenir.files.values) == [Self.sound])
        #expect(fenir.arrived.count == 1)
        live.end(forget: true)
    }

    @Test(.shows("chat.queue")) func liftingTheFingerSendsItTheUsualWay() async {
        let (live, _, model) = await open()
        fenir.online = false
        await until { live.line.told }
        model.household.usualWay = .queue
        for count in 1...2 {
            let finger = model.held("c")
            await until { model.dictation?.hasSomething == true }
            model.lifted(finger)
            await until { live.known.unsent.count == count }
        }
        #expect(live.known.unsent.map(\.queues) == [nil, true], "the second one waits for what comes of the first")
        live.end(forget: true)
    }

    /// The app broke off while someone spoke. Nothing is sent, and nothing is lost.
    @Test func whatWasSaidBeforeTheAppBrokeOffIsOfferedAndNeverSentByItself() async {
        var (live, _, model) = await open()
        Hears(live).say(Spoken(id: Live.newID(), chat: "c", started: 1000))
        live.end(forget: false)
        (live, _, model) = await open()
        #expect(model.dictation?.phase == .interrupted && model.dictation?.conversation == "c")
        model.interrupted()
        model.lifted(UUID())
        try? await Task.sleep(for: .milliseconds(50))
        #expect(fenir.arrived.isEmpty && fenir.files.isEmpty)
        model.sendDictation()
        await until { fenir.arrived.count == 1 && live.known.uploads.isEmpty }
        #expect(model.dictation == nil)
        live.end(forget: true)
    }

    /// A call in the first moment of it. Only a finger that lifts so early didn't mean it.
    @Test func howeverShortItWasAnInterruptionKeepsIt() async {
        let (live, _, model) = await open()
        (model.household.microphone as? Hears)?.much = .little
        let finger = model.held("c")
        model.taken(finger)
        #expect(model.dictation?.phase == .interrupted)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.dictation != nil && fenir.arrived.isEmpty && !files().isEmpty)
        model.sendDictation()
        await until("it is sent") { fenir.arrived.count == 1 && live.known.uploads.isEmpty }
        model.lifted(model.held("c"))
        #expect(model.dictation == nil)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(fenir.arrived.count == 1)
        live.end(forget: true)
    }

    /// The system ended it, and the finger leaves before word of that has come.
    @Test func aLiftAfterTheSystemEndedItSendsNothing() async {
        let (live, _, model) = await open()
        let microphone = model.household.microphone as? Hears
        microphone?.isCut = true
        for much in [Hears.Much.enough, .little] {
            microphone?.much = much
            let finger = model.held("c")
            if much == .enough { await until { model.dictation?.hasSomething == true } }
            model.lifted(finger)
            await until("it waits") { model.dictation?.phase == .interrupted }
            #expect(fenir.arrived.isEmpty && live.known.unsent.isEmpty && files().count == 2)
            model.endDictation()
            #expect(model.dictation == nil && files().isEmpty)
        }
        microphone?.much = .enough
        _ = model.held("c")
        await until { model.dictation?.hasSomething == true }
        model.sendDictation()
        await until("the button sends it") { fenir.arrived.count == 1 }
        live.end(forget: true)
    }

    @Test func aMicrophoneThatNeverBeganLeavesNothing() async {
        let (live, _, model) = await open()
        (model.household.microphone as? Hears)?.much = .nothing
        model.talk(to: "c")
        await until("it says so") { stage.told.count == 1 }
        #expect(model.dictation == nil && files().isEmpty)
        (model.household.microphone as? Hears)?.much = .refused
        model.talk(to: "c")
        await until("another app isn't why") { stage.told.count == 2 }
        #expect(stage.told[1].contains("-50") && model.dictation == nil && files().isEmpty)
        live.end(forget: true)
    }

    /// The server needs long for the words, or doesn't take one of them. Everything else goes on, and that one too, later.
    @Test func whatHasToWaitHoldsUpNothingElse() async throws {
        let (live, conversation, model) = await open()
        fenir.writes = true
        fenir.words = "Water the garden"
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        model.editDictation()
        await until("all of it is there") { fenir.files.values.first == Self.sound }
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data([1, 2, 3]).write(to: file)
        _ = await conversation.attach([Picked(file: file, name: "a.txt")])
        await until("the file is there") { fenir.files.values.contains(Data([1, 2, 3])) }
        let said = live.known.uploads.first { $0.writes }!.id, asked = fenir.asked.count
        fenir.fate = { _, path in path.contains(said) ? .no(404, "Not here") : .answers }
        await until("it is asked for more than a few times") { fenir.asked.dropFirst(asked).filter { $0.contains(said) }.count > 8 }
        #expect(live.known.uploads.contains { $0.writes } && model.dictation == nil && stage.told.isEmpty)
        fenir.fate = { _, _ in .answers }
        fenir.writes = false
        await until("the words") { model.draft == "Water the garden" }
        live.end(forget: true)
    }

    /// The disk is full as it is sent. Until the outbox could be saved, the phone finds it some other way.
    @Test func whatCouldntBeSavedAsSentIsFoundAgain() async throws {
        var (live, conversation, model) = await open()
        fenir.online = false
        await until { live.line.told }
        let outbox = live.recordings.folder.appending(path: "unsent.json")
        try? FileManager.default.removeItem(at: outbox)
        try FileManager.default.createDirectory(at: outbox.appending(path: "in the way"), withIntermediateDirectories: true)
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        model.sendDictation()
        await until { live.known.unsent.count == 1 }
        #expect(live.leftSpoken().isEmpty && live.waitsHere == 1)
        live.end(forget: false)
        live.recordings.finish()
        try FileManager.default.removeItem(at: outbox)
        (live, conversation, model) = await open()
        #expect(live.known.unsent.isEmpty && model.dictation?.phase == .interrupted)
        live.end(forget: true)
    }

    /// Signing out warns of all that only this phone has.
    @Test func everythingThatOnlyThePhoneHasIsCounted() async throws {
        let (live, conversation, model) = await open()
        fenir.online = false
        await until { live.line.told }
        #expect(live.waitsHere == 0)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data([1, 2, 3]).write(to: file)
        _ = await conversation.attach([Picked(file: file, name: "a.txt")])
        #expect(live.waitsHere == 1)
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        #expect(live.waitsHere == 2)
        model.editDictation()
        await until { live.known.uploads.contains { $0.writes } }
        #expect(live.waitsHere == 2)
        live.end(forget: true)
    }

    /// Fenir has the message before it has the recording. Until the last byte is there, signing out would lose it. Files that
    /// the server takes meanwhile don't wait for it.
    @Test func aMessageThatArrivedStillCountsUntilAllOfItIsThere() async throws {
        let (live, conversation, model) = await open()
        fenir.fate = { method, _ in method == "PUT" ? .no(503, "Busy") : .answers }
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        model.sendDictation()
        await until("the message is there") { fenir.arrived.count == 1 && live.known.unsent.isEmpty }
        #expect(live.waitsHere == 1)
        let said = live.known.uploads[0].id
        fenir.fate = { _, path in path.contains(said) ? .no(503, "Busy") : .answers }
        // Larger, so that the recording would always go first.
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), large = Self.sound + Self.sound
        try large.write(to: file)
        _ = await conversation.attach([Picked(file: file, name: "a.txt")])
        await until("the file is there") { fenir.files.values.contains(large) }
        #expect(live.known.uploads.contains { $0.id == said && $0.has < $0.size })
        fenir.fate = { _, _ in .answers }
        await until("all of it is there") { fenir.files[said] == Self.sound }
        await until("only the file in the message box is left") { live.waitsHere == 1 && !live.known.uploads.contains { $0.id == said } }
        live.end(forget: true)
    }

    @Test func thrownAwayIsGone() async {
        let (live, _, model) = await open()
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        model.interrupted()
        #expect(model.dictation?.phase == .interrupted)
        model.endDictation()
        #expect(model.dictation == nil)
        live.saveAndWait()
        #expect(files().isEmpty && fenir.files.isEmpty)
        live.end(forget: true)
    }

    @Test func toEditItItsWordsComeIntoTheMessageBox() async {
        let (live, _, model) = await open()
        fenir.words = "Water the garden"
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        model.editDictation()
        await until("the words") { model.draft == "Water the garden" }
        await until("nothing of it stays there") { fenir.files.isEmpty }
        #expect(fenir.arrived.isEmpty && live.known.uploads.isEmpty)
        live.end(forget: true)
    }

    @Test func whatCouldntBeWrittenOutIsStillThere() async {
        let (live, _, model) = await open()
        model.talk(to: "c")
        await until { model.dictation?.hasSomething == true }
        model.editDictation()
        await until("it is offered again") { model.dictation?.phase == .interrupted }
        #expect(stage.told.count == 1 && fenir.arrived.isEmpty)
        model.sendDictation()
        await until { fenir.arrived.count == 1 && live.known.uploads.isEmpty }
        live.end(forget: true)
    }

    @Test(.shows("household.isolation")) func nobodyElseGetsIt() async {
        let (live, _, _) = await open()
        Hears(live).say(Spoken(id: Live.newID(), chat: "c", started: 1000))
        let (other, _, theirs) = await open("ben")
        #expect(theirs.dictation == nil && other.leftSpoken().isEmpty)
        live.end(forget: true)
        await until("nothing of it is left") { files().isEmpty }
        other.end(forget: true)
    }

    @Test func withoutPermissionNothingStarts() async {
        let (live, _, model) = await open()
        (model.household.microphone as? Hears)?.isAllowed = false
        model.talk(to: "c")
        #expect(model.dictation == nil)
        await until("it says why") { stage.told.count == 1 }
        live.end(forget: true)
    }
}
