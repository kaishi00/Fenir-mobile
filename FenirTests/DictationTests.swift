import Foundation
import Testing
import UIKit
@testable import Fenir

/// "An interrupted gesture or incoming phone call must never accidentally send a recording."
@MainActor struct DictationTests {
    let nova = MadeUp.talk(.sample("Nova"), messages: [], source: Silent())
    let scout = MadeUp.talk(.sample("Scout"), messages: [], source: Silent())
    let model: AppModel
    let stage = FakeStage()

    init() {
        model = AppModel(household: Household(person: Person(name: "Ana", role: ""), conversations: [nova, scout], goingOn: [], comingUp: [],
                                              microphone: MadeUpMicrophone { _ in AsyncStream { $0.yield("Move"); $0.yield("it") } }))
        stage.model = model
        model.stage = stage
    }

    @discardableResult private func said(_ id: String) async -> UUID {
        let hold = model.held(id)
        await heard()
        return hold
    }

    private func tapped(_ id: String) async {
        model.talk(to: id)
        await heard()
    }

    private func heard() async {
        while model.dictation?.words.count != 2 { await Task.yield() }
    }

    @Test func liftingTheFingerSends() async {
        let finger = await said("Nova")
        model.lifted(finger)
        #expect(nova.said == ["Move it"])
        #expect(model.dictation == nil)
        #expect(model.current == "Nova")
    }

    @Test func anInterruptionKeepsItUnsent() async {
        let finger = await said("Nova")
        model.interrupted()
        #expect(model.dictation?.phase == .interrupted)
        // The finger is still on the glass, and comes up afterwards.
        model.lifted(finger)
        model.interrupted()
        #expect(nova.said.isEmpty)
        #expect(model.dictation?.text == "Move it")
        model.sendDictation()
        #expect(nova.said == ["Move it"])
    }

    @Test func anotherFingerNeverSends() async {
        let first = await said("Nova")
        let second = model.held("Scout")
        model.lifted(second)
        #expect(nova.said.isEmpty && scout.said.isEmpty)
        #expect(model.dictation?.phase == .held)
        model.taken(second)
        #expect(model.dictation?.phase == .held)
        model.lifted(first)
        #expect(nova.said == ["Move it"])
    }

    @Test func aFingerCantSendWhatAnotherOneStarted() async {
        let first = model.held("Nova")
        model.interrupted() // nothing was said yet, so nothing is kept
        let second = await said("Scout")
        model.lifted(first)
        #expect(scout.said.isEmpty && nova.said.isEmpty)
        model.lifted(second)
        #expect(scout.said == ["Move it"])
    }

    @Test func twoFingersStartNothing() {
        model.fingers = 2
        let finger = model.held("Nova")
        #expect(model.dictation == nil)
        model.lifted(finger)
        #expect(nova.said.isEmpty)
    }

    @Test func theReleaseIsNoTap() async throws {
        let finger = await said("Nova")
        model.interrupted()
        model.endDictation()
        try await Task.sleep(for: .milliseconds(100))
        model.talk(to: "Nova") // the finger is still down
        #expect(model.dictation == nil)
        model.lifted(finger)
        model.talk(to: "Nova")
        #expect(model.dictation == nil)
        // A moment later a tap is one again. On a busy computer that moment takes longer.
        await until("a tap counts") { model.talk(to: "Nova"); return model.dictation != nil }
        #expect(model.dictation != nil)
    }

    @Test func slidingUpLetsTheFingerGoWithoutSending() async {
        let finger = await said("Nova")
        model.slidUp(finger)
        model.lifted(finger)
        #expect(nova.said.isEmpty)
        #expect(model.dictation?.phase == .open)
        model.interrupted()
        #expect(nova.said.isEmpty)
        #expect(model.dictation?.text == "Move it")
    }

    @Test func nothingSaidIsNothingKept() {
        model.lifted(model.held("Nova"))
        #expect(model.dictation == nil)
        _ = model.held("Nova")
        model.interrupted()
        #expect(model.dictation == nil)
        #expect(nova.said.isEmpty)
    }

    /// "Should remain attached to the exact conversation it started in, even while you browse other bots."
    @Test func itStaysWithItsConversation() async {
        await tapped("Nova")
        model.open("Scout")
        model.talk(to: "Scout")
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
        await tapped("Nova")
        model.editDictation()
        #expect(model.current == "Nova")
        #expect(model.draft == "Also Move it")
        #expect(nova.said.isEmpty)
        model.open("Scout")
        #expect(model.draft == "")
    }

    /// A message that was taken back can take a while, and the person went on meanwhile.
    @Test func wordsThatComeBackLateDontPullAnyoneAway() {
        model.open("Nova")
        model.write("Also")
        model.open("Scout")
        let asked = model.writeRequests
        model.giveBack("Move it", in: "Nova")
        #expect(model.current == "Scout" && model.draft == "" && model.writeRequests == asked)
        model.open("Nova")
        #expect(model.draft == "Also Move it")
        model.giveBack("now", in: "Nova")
        #expect(model.draft == "Also Move it now" && model.writeRequests == asked + 1)
    }
}

@MainActor final class FakeStage: Stage {
    weak var model: AppModel?
    func open(_ conversation: String?) { model?.went(to: conversation) }
    func show(_ conversation: String) { open(conversation) }
    func openSettings() {}
    func openSettings(at place: SettingsPlace) {}
    func openPlan(at place: PlanPlace) {}
    func closeSettings() {}
    func dockChanged() {}
    func buzz(strong: Bool) {}
    func conversationsChanged() {}
    private(set) var told: [String] = []
    func tell(_ text: String, settings: Bool) { told.append(text) }
    func pick(_ from: PickFrom, for conversation: String) {}
    func pickPicture(_ from: PickFrom, _ picked: @escaping (@escaping () async -> Picked?) -> Void) {}
    func look(at file: URL, _ attached: Attached) {}
}

@MainActor struct Silent: Answering {
    func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart> { AsyncStream { _ in } }
}

extension Bot {
    static func sample(_ name: String) -> Bot { Bot(id: name, name: name, role: "", face: .picture(UIImage()), color: .gray) }
}

extension Conversation {
    var said: [String] {
        messages.compactMap { if case .mine(let mine) = $0.kind { mine.text } else { nil } }
    }
}
