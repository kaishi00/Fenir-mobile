import Foundation
import Testing
@testable import Fenir

/// What is known of a chat, as its transcript shows it.
@MainActor struct TalkTests {
    private func known(_ messages: [[String: Any]], chat: [String: Any] = [:], unsent: [Unsent] = []) throws -> Known {
        var known = Known()
        let all: [String: Any] = ["id": "c", "bot": "b", "kind": "bot-chat", "n": 1, "title": "", "created": 1, "active": 1, "doing": "nothing"]
        known.state.apply(.chat(try read(Wire.Chat.self, all.merging(chat) { $1 })))
        for (at, message) in messages.enumerated() {
            let whole = ["chat": "c", "n": at + 2, "created": at + 1, "text": "", "from": "model", "state": "done", "model": ["account": "a", "model": "m"]].merging(message) { $1 }
            known.state.apply(.message(try read(Wire.Message.self, whole)))
        }
        known.unsent = unsent
        return known
    }
    private func read<T: Decodable>(_: T.Type, _ what: [String: Any]) throws -> T { try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: what)) }
    private func answer(_ message: Message?) -> Answer? { if case .answer(let answer) = message?.kind { answer } else { nil } }
    private func approval(_ more: [String: Any]) -> [String: Any] {
        ["kind": "approval", "id": "q", "of": "command", "value": "rm old.txt", "title": "Kiko wants to delete a file.", "may": ["once", "chat", "always"], "answer": "open"].merging(more) { $1 }
    }

    @Test(.shows("commands.ask")) func aQuestionStandsUnderItsAnswerWithTheWholeCommand() throws {
        let all = Talk.messages(of: "c", in: try known([["id": "m", "text": "I’ll look.", "state": "writing", "did": [approval([:])]]]))
        #expect(all.map(\.id) == ["m", "m/q"])
        guard case .approval(let asked) = all[1].kind else { return #expect(Bool(false)) }
        #expect(asked.command == "rm old.txt" && asked.may == [.once, .chat, .always] && all[1].waitsForPerson)
        // A yes that only a newer server knows isn't offered, and what was decided can't be pressed again.
        let later = Talk.messages(of: "c", in: try known([["id": "m", "did": [approval(["may": ["once", "forever"], "answer": "declined"])]]]))
        #expect(later.map(\.kind) == [.decided(Decided(title: "Kiko wants to delete a file.", words: "You said no, so it didn’t run.", allowed: false))])
        let late = Talk.messages(of: "c", in: try known([["id": "m", "did": [approval(["answer": "withdrawn"])]]]))
        #expect(late.map(\.kind) == [.decided(Decided(title: "Kiko wants to delete a file.", words: "Nobody allowed it, so it didn’t run.", allowed: false))])
    }

    /// Each says what a press does, and what a newer server asks isn't taken for a command.
    @Test(.shows("commands.ask")) func aCardSaysWhatItIsAbout() throws {
        func card(_ of: String, _ more: [String: Any] = [:]) throws -> Approval? {
            let all = Talk.messages(of: "c", in: try known([["id": "m", "did": [approval(["of": of, "value": "there", "may": ["once"]].merging(more) { $1 })]]]))
            return if case .approval(let asked) = all.last?.kind { asked } else { nil }
        }
        for (of, yes, no) in [("push", "Push it", "Don’t push"), ("merge", "Bring it in", "Not yet"), ("repository", "Add it", "Don’t add it"), ("access", "Change it", "Leave it as it is"), ("at-browser", "It’s done", "Go on without it"), ("machine", "Run once", "Don’t run")] {
            let asked = try #require(try card(of))
            #expect(asked.may == [.once] && asked.says(.once) == yes && asked.says(.declined) == no && asked.canDecline && asked.more != nil, "\(of)")
        }
        // It waits for the newest anyway.
        let older = try #require(try card("older", ["command": "Its computer is off."]))
        #expect(older.says(.once) == "Begin anyway" && !older.canDecline && older.command == "Its computer is off." && older.more?.contains("there") == true)
        #expect(try card("push")?.more?.contains("there") == true)
        #expect(try card("repository")?.command == "there")
        let new = try #require(try card("teleport"))
        #expect(new.may.isEmpty && new.canDecline && new.command == nil && new.says(.declined) == "Don’t allow")
        #expect(try card("command", ["may": ["always"], "giver": "gone"])?.says(.always) == "Always run exactly this for the other bot")
        #expect(try card("command", ["boxed": true])?.more != card("command")?.more)
    }

    @Test(.shows("commands.ask")) func whatAYesIsForIsAlwaysThere() throws {
        func more(_ of: String, _ value: String, _ title: String) throws -> String? {
            let all = Talk.messages(of: "c", in: try known([["id": "m", "did": [approval(["of": of, "value": value, "title": title])]]]))
            guard case .approval(let asked) = all.last?.kind else { return nil }
            return asked.more
        }
        #expect(try more("site", "example.com", "Kiko wants to run a command that reaches example.com.")?.contains("reaches example.com.") == true)
        // Another one that only looks like it is no excuse.
        #expect(try more("site", "example.com", "Kiko wants to run a command that reaches notexample.com.")?.contains("reaches example.com.") == true)
        #expect(try more("site", "example.com", "Kiko wants to run a command.")?.contains("example.com") == true)
        let two = try more("site", "a.example b.example", "Kiko wants to run a command that reaches 2 sites.")
        #expect(two?.contains("a.example") == true && two?.contains("b.example") == true)
        #expect(try more("file", "a.example f1 my notes.txt", "Kiko wants to give a.example the file “my notes.txt”.")?.contains("“my notes.txt”") == true)
        let unclear = Talk.messages(of: "c", in: try known([["id": "m", "did": [approval(["of": "file", "value": "a.example"])]]]))
        guard case .approval(let nobody) = unclear.last?.kind else { return #expect(Bool(false)) }
        #expect(nobody.may.isEmpty)
        for nowhere in ["", "  "] {
            let all = Talk.messages(of: "c", in: try known([["id": "m", "did": [approval(["of": "site", "value": nowhere])]]]))
            guard case .approval(let asked) = all.last?.kind else { return #expect(Bool(false)) }
            #expect(asked.may.isEmpty)
        }
        // Two files with one name are two cards.
        #expect(try more("file", "a.example 01234567-1 notes.txt", "") != more("file", "a.example 01234567-2 notes.txt", ""))
        let cut = try more("file", "a.example f1 my very long notes.txt", "Kiko wants to give a.example the file “my very…”.")
        #expect(cut?.contains("a.example") == true && cut?.contains("my very long notes.txt") == true)
    }

    @Test func whatItDoesIsShownWhileItDoes() throws {
        let work: [String: Any] = ["tools": [["tool": "search_web", "times": 2], ["tool": "read", "times": 1]], "ms": 4200, "now": ["tool": "read", "of": "https://example.com/beans", "started": 1]]
        let now = answer(Talk.messages(of: "c", in: try known([["id": "m", "state": "writing", "work": work]])).first)
        #expect(now?.state == .thinking && now?.steps.map(\.kind) == [.search, .search, .read] && now?.steps.last?.detail == "https://example.com/beans" && now?.isBetweenSteps == false)
        let done = answer(Talk.messages(of: "c", in: try known([["id": "m", "text": "In May.", "work": ["tools": work["tools"]!, "ms": 4200]]])).first)
        #expect(done?.steps.count == 3 && done?.workedSeconds == 4 && done?.isBetweenSteps == true)
    }

    @Test(.shows("chat.recover", "chat.retry")) func whyAnAnswerStoppedIsSaid() throws {
        let cut = ["id": "m", "text": "It was", "state": "interrupted"]
        let all = Talk.messages(of: "c", in: try known([cut]))
        #expect(answer(all.first)?.end?.canAskAgain == true && answer(all.first)?.text == "It was")
        // Only the last one can be asked again, and not twice.
        #expect(answer(Talk.messages(of: "c", in: try known([cut, ["id": "n", "text": "Yes"]])).first)?.end?.canAskAgain == false)
        #expect(answer(Talk.messages(of: "c", in: try known([cut]), saying: ["m"]).first)?.end?.canAskAgain == false)
        let waits = answer(Talk.messages(of: "c", in: try known([["id": "m", "state": "writing", "problem": "The model is busy."]])).first)
        #expect(waits?.waitsFor == "The model is busy. It tries again in a moment.")
        #expect(answer(Talk.messages(of: "c", in: try known([["id": "m", "state": "failed", "problem": "The key was refused."]])).first)?.end?.why == "The key was refused.")
    }

    @Test(.shows("app.slow-connection")) func whatIsSentStandsThereAtOnceAndOnce() throws {
        let one = Unsent(id: "x", chat: "c", text: "Hello", created: 9), other = Unsent(id: "y", chat: "other", text: "Not here", created: 9)
        func mine(_ known: Known, isOffline: Bool = false, now: Int = 10) -> [Mine] { Talk.messages(of: "c", in: known, isOffline: isOffline, now: now).compactMap { if case .mine(let mine) = $0.kind { mine } else { nil } } }
        #expect(mine(try known([], unsent: [one, other])) == [Mine("Hello", state: .leaving)])
        #expect(mine(try known([], unsent: [one]), isOffline: true) == [Mine("Hello", state: .waits)])
        // It takes longer than usual, and nobody has said that it is there.
        var leaves = one
        leaves.how = .sending
        #expect(mine(try known([], unsent: [leaves])) == [Mine("Hello", state: .leaving)])
        #expect(mine(try known([], unsent: [leaves]), now: 5000) == [Mine("Hello", state: .sending)])
        #expect(mine(try known([], unsent: [one]), now: 5000) == [Mine("Hello", state: .behind)])
        // It arrived, and this phone doesn't know yet.
        #expect(mine(try known([["id": "x", "text": "Hello", "from": "person"]], unsent: [one])) == [Mine("Hello")])
        let waiting: [String: Any] = ["waiting": [["id": "x", "text": "Hello", "how": "after", "created": 9]]]
        #expect(mine(try known([], chat: waiting, unsent: [one])) == [Mine("Hello", state: .queued(InQueue()))])
        var no = one
        (no.how, no.why) = (.refused, "Too long.")
        #expect(mine(try known([], unsent: [no])) == [Mine("Hello", state: .refused("Too long."))])
    }

    @Test func whatIsOnlyForTheBotIsNotShown() throws {
        let all = Talk.messages(of: "c", in: try known([["id": "m", "from": "fenir", "text": "For the bot", "card": ["kind": "something-new"]], ["id": "n", "from": "fenir", "text": "Call the dentist", "card": ["kind": "reminder"]]]))
        #expect(all.map(\.kind) == [.reminder(Reminder(words: "Call the dentist", isFresh: false))])
    }

    @Test func onlyWhatDiffersIsDrawnAgain() {
        func said(_ id: String, _ text: String = "Hi") -> Message { Message(id: id, at: .now, kind: .mine(Mine(text))) }
        func answered(_ id: String, _ text: String, _ state: Answer.State) -> Message { Message(id: id, at: .now, kind: .answer(Answer(text: text, state: state))) }
        let changes = Conversation.changes
        #expect(changes([said("1")], [said("1"), said("2")], "2") == [.came(["2"], mine: "2")])
        // The server gives it another time, which changes nothing that is seen.
        #expect(changes([said("1")], [Message(id: "1", at: .distantPast, kind: .mine(Mine("Hi")))], nil).isEmpty)
        #expect(changes([answered("1", "", .thinking)], [answered("1", "Ye", .writing)], nil) == [.wrote("1")])
        #expect(changes([answered("1", "Ye", .writing)], [answered("1", "Yes", .done), answered("2", "", .thinking)], nil) == [.finished("1"), .came(["2"], mine: nil)])
        #expect(changes([answered("1", "Yes, but", .writing)], [answered("1", "No", .writing)], nil) == [.replaced])
        #expect(changes([said("2"), said("3")], [said("1"), said("2"), said("3")], nil) == [.older])
        #expect(changes([said("1"), said("2")], [said("2")], nil) == [.replaced])
        // How a task is changes its line alone, also long after the answer that started it.
        func with(_ status: TaskStatus?, _ text: String = "Yes", _ state: Answer.State = .done) -> Message { Message(id: "1", at: .now, kind: .answer(Answer(text: text, state: state, tasks: status.map { [TaskLine(task: "t", title: "T", status: $0)] } ?? []))) }
        #expect(changes([with(.running)], [with(.done)], nil) == [.tasks("1")] && changes([with(nil)], [with(.running)], nil) == [.tasks("1")])
        #expect(changes([with(.running, "", .thinking)], [with(.done, "Ye", .writing)], nil) == [.tasks("1"), .wrote("1")])
        #expect(changes([with(.running)], [with(nil)], nil) == [.replaced] && changes([with(.running)], [with(.done, "No")], nil) == [.replaced])
        #expect(changes([], [said("1")], nil) == [.replaced] && changes([said("1")], [said("1")], nil).isEmpty)
    }

    @Test func aBotsJobIsItsFirstSentence() {
        #expect(Feed.job("Looks after the house. It knows the boiler.") == "Looks after the house")
        #expect(Feed.job("  Version 2.5 of Kiko\nMore") == "Version 2.5 of Kiko" && Feed.job(nil) == "")
        #expect(Feed.job(String(repeating: "a", count: 90)).count == 60)
    }
}
