import Foundation
import Testing
@testable import Fenir

/// A microphone that has heard something by the time it is asked. What it heard is a file, as the real one's is.
@MainActor private final class Hears: Microphone {
    let live: Live
    var isAllowed: Bool? = true
    private var taken: Set<String> = []
    init(_ live: Live) { self.live = live }

    func ask() async -> Bool { true }
    func record(for chat: String) -> any Recording {
        let spoken = Spoken(id: Live.newID(), chat: chat, started: Live.now())
        taken.insert(spoken.id)
        say(spoken)
        return Sound(spoken, live.recordings) {}
    }
    func say(_ spoken: Spoken) {
        try! live.recordings.write(spoken)
        try! SpokenTests.sound.write(to: live.recordings.sound(spoken.id))
    }
    func left() -> [(spoken: Spoken, recording: any Recording)] {
        live.leftSpoken().filter { !taken.contains($0.id) }.map { spoken in (spoken, Sound(spoken, live.recordings) { [weak self] in self?.taken.insert(spoken.id) }) }
    }

    private final class Sound: Recording {
        let heard = AsyncStream<Caught> { $0.yield(.loud(0.5)); $0.yield(.something) }
        let isSound = true
        let spoken: Spoken, saves: Saves, decided: () -> Void
        init(_ spoken: Spoken, _ saves: Saves, _ decided: @escaping () -> Void) { (self.spoken, self.saves, self.decided) = (spoken, saves, decided) }
        func end() async -> Spoken? { decided(); return spoken }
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
