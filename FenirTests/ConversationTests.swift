import Foundation
import Testing
@testable import Fenir

@MainActor struct ConversationTests {
    private struct Says: Answering {
        var steps: [Step] = []
        let words: [String]
        func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart> {
            AsyncStream { stream in
                steps.forEach { stream.yield(.step($0)) }
                words.forEach { stream.yield(.word($0)) }
                stream.finish()
            }
        }
    }

    /// Answers with what it was told.
    private struct Repeats: Answering {
        func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart> {
            AsyncStream { stream in
                stream.yield(.word(said))
                stream.finish()
            }
        }
    }

    private func answers(_ conversation: Conversation) -> [Answer] {
        conversation.messages.compactMap { if case .answer(let answer) = $0.kind { answer } else { nil } }
    }

    @Test func anAnswerComesWordByWord() async {
        let talk = MadeUp.talk(.sample("Nova"), messages: [], source: Says(words: ["Yes,", "tomorrow."]))
        var changes: [Conversation.Change] = []
        talk.changed = { changes.append($0) }
        talk.send("Can you?")
        #expect(talk.activity == .thinks)
        while talk.isAnswering { await Task.yield() }
        #expect(changes == [.came(["1", "2"], mine: "1"), .wrote("2"), .wrote("2"), .finished("2")])
        #expect(answers(talk) == [Answer(text: "Yes, tomorrow.")])
        // Nobody was looking, so it is new until the chat is opened.
        #expect(talk.activity == .hasNews)
        talk.isOpen = true
        #expect(talk.activity == .rests)
    }

    @Test func whatWasDoneStaysAsOneLine() async {
        let step = Step(kind: .search, purpose: "Looking", detail: "noise"), page = Step(kind: .read, purpose: "Reading", detail: "a page")
        let talk = MadeUp.talk(.sample("Scout"), messages: [], source: Says(steps: [step, step, page], words: ["Yes."]))
        talk.send("Is it quiet?")
        while talk.isAnswering { await Task.yield() }
        #expect(answers(talk).first?.workInShort == "Searched twice, read a page, 1 s")
        let did = { (kinds: [Step.Kind]) in Answer(text: "Done", steps: kinds.map { Step(kind: $0, purpose: "", detail: "") }).workInShort }
        #expect(did([.search]) == "Searched once" && did([.search, .search, .search]) == "Searched 3 times")
        #expect(did([.run]) == "Ran a command" && did([.read, .read, .run, .run]) == "Read 2 pages, ran 2 commands")
    }

    @Test func stoppingEndsIt() {
        let talk = MadeUp.talk(.sample("Nova"), messages: [], source: Silent())
        talk.isOpen = true
        talk.send("Go")
        talk.stop()
        #expect(talk.activity == .rests)
        #expect(answers(talk).first?.state == .done)
    }

    @Test func aDecisionIsTakenOnce() {
        let ask = Message(id: "1", at: .now, kind: .approval(Approval(title: "Run it?", about: "", command: "ls")))
        let talk = MadeUp.talk(.sample("Nova"), messages: [ask], source: Silent())
        #expect(talk.activity == .needsYou)
        talk.decide("1", .declined)
        talk.decide("1", .once)
        #expect(talk.waiting == nil)
        #expect(talk.messages.map(\.kind) == [.decided(Decided(title: "Run it?", words: "You said no, so it didn’t run.", allowed: false))])
        #expect(!talk.isAnswering)
    }

    /// Says one word and goes on thinking.
    private struct GoesOn: Answering {
        func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart> {
            AsyncStream { $0.yield(.word("Well,")) }
        }
    }

    @Test(arguments: [false, true]) func aDecisionDuringAnAnswerEndsThatOne(hasBegun: Bool) async {
        let ask = Message(id: "1", at: .now, kind: .approval(Approval(title: "Run it?", about: "", command: "ls")))
        let talk = hasBegun ? MadeUp.talk(.sample("Nova"), messages: [ask], source: GoesOn()) : MadeUp.talk(.sample("Nova"), messages: [ask], source: Silent())
        talk.send("Go")
        if hasBegun { await until("it writes") { answers(talk).first?.text == "Well," } }
        talk.decide("1", .once)
        #expect(answers(talk).filter { $0.state != .done }.count == 1)
        #expect(answers(talk).count == (hasBegun ? 2 : 1))
        talk.stop()
        #expect(!talk.isAnswering && answers(talk).allSatisfy { $0.state == .done })
    }

    /// What a decision sends is the same in every language.
    @Test func aDecisionIsNotSentAsItIsShown() async {
        let ask = Message(id: "1", at: .now, kind: .approval(Approval(title: "Run it?", about: "", command: "ls")))
        let talk = MadeUp.talk(.sample("Nova"), messages: [ask], source: Repeats())
        talk.decide("1", .once)
        while talk.isAnswering { await Task.yield() }
        #expect(answers(talk).map(\.text) == ["once"])
    }
}

struct SwipeTests {
    @Test func whatIsSaidHasItsOwnDirection() {
        #expect("مرحبا Nova".startsAtTheRight && "12 שלום".startsAtTheRight)
        #expect(!"Hello مرحبا".startsAtTheRight && !"你好".startsAtTheRight && !"12".startsAtTheRight)
    }

    @Test func aSwipeFinishesWhenItIsFarOrFast() {
        #expect(Swipe.finishes(distance: 150, speed: 0, width: 393))
        #expect(!Swipe.finishes(distance: 120, speed: 0, width: 393))
        #expect(Swipe.finishes(distance: 40, speed: 500, width: 393))
        #expect(!Swipe.finishes(distance: 20, speed: 500, width: 393))
        #expect(!Swipe.finishes(distance: 300, speed: -400, width: 393), "turned around")
        // Handed over all at once by a busy phone, it is still as long as it was.
        #expect(Swipe.sinceSeen(11) == 1 && Swipe.sinceSeen(-6) == 0)
        #expect(Swipe.finishes(distance: -Swipe.sinceSeen(-300), speed: 0, width: 393))
    }

    @Test func aSentMessageStartsInTheBoxAndLandsInItsPlace() {
        let flight = Flight(message: "1", start: CGPoint(x: 70, y: 800), began: 10)
        #expect(flight.left(to: CGPoint(x: 200, y: 600), at: 10) == CGPoint(x: -130, y: 200))
        #expect(flight.left(to: CGPoint(x: 200, y: 500), at: 10.5) == .zero, "wherever its place is by then")
    }

    @Test func whatComesInOnlyAddsToTheWayLeft() {
        var page = Glide()
        page.add(80)
        #expect(page.go(for: 0.085) && abs(page.left - 80 / M_E) < 0.01)
        let left = page.left
        page.add(24)
        #expect(page.left == left + 24)
        var pictures = 0
        while page.go(for: 1 / 120) { pictures += 1 }
        #expect(page.left == 0 && pictures < 80)
    }

    @Test func settingsHeaderFoldsIntoTheCorner() {
        let open = SettingsFold(scrolled: 0, top: 59, width: 393), folded = SettingsFold(scrolled: 300, top: 59, width: 393)
        #expect(open.height == 219 && open.circle == 76 && open.circleCenter == CGPoint(x: 62, y: 155))
        #expect(folded.height == 111 && folded.circle == 34 && folded.circleCenter == CGPoint(x: 363, y: 81))
        #expect(SettingsFold.rest(for: 40) == 0)
        #expect(SettingsFold.rest(for: 60) == 108)
        #expect(SettingsFold.rest(for: 500) == 500)
    }

    @Test func aColorGetsWordsThatCanBeRead() {
        #expect(BotColor(red: 0.93, green: 0.69, blue: 0.5).takesDarkWords)
        #expect(!BotColor(red: 0.12, green: 0.25, blue: 0.3).takesDarkWords)
        let red = BotColor(strongestIn: Array(repeating: [200, 30, 30, 255], count: 64).flatMap { $0 })
        #expect(red.red > 0.9 && red.takesDarkWords)
        #expect(BotColor(strongestIn: Array(repeating: [90, 90, 90, 255], count: 64).flatMap { $0 }) == .gray)
    }
}
