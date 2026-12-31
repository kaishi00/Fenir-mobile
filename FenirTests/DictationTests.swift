import Foundation
import Testing
@testable import Fenir

/// "An interrupted gesture or incoming phone call must never accidentally send a recording."
@MainActor struct DictationTests {
    let nova = Conversation(bot: .sample("Nova"), messages: [], source: Silent())
    let scout = Conversation(bot: .sample("Scout"), messages: [], source: Silent())
    let model: AppModel
    let stage = FakeStage()

    init() {
        model = AppModel(household: Household(person: Person(name: "Ana", role: ""), conversations: [nova, scout], goingOn: [], comingUp: [],
                                              hears: { _ in AsyncStream { $0.yield("Move"); $0.yield("it") } }))
        stage.model = model
        model.stage = stage
    }

    private func said(_ id: String, held: Bool = true) async {
        model.talk(to: id, held: held)
        while model.dictation?.words.count != 2 { await Task.yield() }
    }

    @Test func liftingTheFingerSends() async {
        await said("Nova")
        model.lifted()
        #expect(nova.said == ["Move it"])
        #expect(model.dictation == nil)
        #expect(model.current == "Nova")
    }

    @Test func anInterruptionKeepsItUnsent() async {
        await said("Nova")
        model.interrupted()
        #expect(model.dictation?.phase == .interrupted)
        // The finger is still on the glass, and comes up afterwards.
        model.lifted()
        model.interrupted()
        #expect(nova.said.isEmpty)
        #expect(model.dictation?.text == "Move it")
        model.sendDictation()
        #expect(nova.said == ["Move it"])
    }

    @Test func slidingUpLetsTheFingerGoWithoutSending() async {
        await said("Nova")
        model.slidUp()
        model.lifted()
        #expect(nova.said.isEmpty)
        #expect(model.dictation?.phase == .open)
        model.interrupted()
        #expect(nova.said.isEmpty)
        #expect(model.dictation?.text == "Move it")
    }

    @Test func nothingSaidIsNothingKept() {
        model.talk(to: "Nova", held: true)
        model.lifted()
        #expect(model.dictation == nil)
        model.talk(to: "Nova", held: true)
        model.interrupted()
        #expect(model.dictation == nil)
        #expect(nova.said.isEmpty)
    }

    /// "Should remain attached to the exact conversation it started in, even while you browse other bots."
    @Test func itStaysWithItsConversation() async {
        await said("Nova", held: false)
        model.open("Scout")
        model.talk(to: "Scout", held: false)
        #expect(model.dictation?.conversation == "Nova")
        model.sendDictation()
        #expect(nova.said == ["Move it"])
        #expect(scout.said.isEmpty)
        #expect(model.current == "Nova")
    }

    @Test func editingPutsItIntoItsOwnMessageBox() async {
        model.open("Nova")
        model.write("Also")
        model.open("Scout")
        await said("Nova", held: false)
        model.editDictation()
        #expect(model.current == "Nova")
        #expect(model.draft == "Also Move it")
        #expect(nova.said.isEmpty)
        model.open("Scout")
        #expect(model.draft == "")
    }
}

@MainActor final class FakeStage: Stage {
    weak var model: AppModel?
    func open(_ conversation: String?) { model?.went(to: conversation) }
    func openSettings() {}
    func closeSettings() {}
    func dockChanged() {}
    func buzz(strong: Bool) {}
}

@MainActor struct Silent: Answering {
    func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart> { AsyncStream { _ in } }
}

extension Bot {
    static func sample(_ name: String) -> Bot { Bot(id: name, name: name, role: "", picture: name, color: .gray) }
}

extension Conversation {
    var said: [String] {
        messages.compactMap { if case .mine(let text, _) = $0.kind { text } else { nil } }
    }
}
