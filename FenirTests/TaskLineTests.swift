import Foundation
import Testing
@testable import Fenir

/// Tasks in the chat that they belong to. The web app's place.test.ts has the same cases.
@MainActor struct TaskLineTests {
    private func read<T: Decodable>(_: T.Type, _ what: [String: Any]) throws -> T { try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: what)) }
    private func message(_ id: String, _ at: Int, _ more: [String: Any]) throws -> Wire.Message {
        try read(Wire.Message.self, ["id": id, "chat": "c", "n": at, "created": at, "text": "", "from": "fenir"].merging(more) { $1 })
    }
    private func person(_ at: Int) throws -> Wire.Message { try message("p", at, ["from": "person", "text": "Hello"]) }
    private func answer(_ id: String, _ at: Int, _ tasks: [String] = [], _ state: String = "done", _ more: [String: Any] = [:]) throws -> Wire.Message {
        try message(id, at, ["from": "model", "text": "Words", "state": "done", "model": ["account": "a", "model": "m"], "did": tasks.map { ["kind": "task", "task": $0, "title": $0.uppercased(), "state": state] }].merging(more) { $1 })
    }
    private func came(_ task: String, _ at: Int, _ card: [String: Any] = [:], _ more: [String: Any] = [:]) throws -> Wire.Message {
        try message("came-\(task)-\(at)", at, ["text": "Report", "card": ["kind": "task", "task": task, "title": task.uppercased(), "state": "done"].merging(card) { $1 }].merging(more) { $1 })
    }
    private func look(_ all: Wire.Message...) -> [String] {
        let placed = Placed(all)
        return placed.rows.map { row in row.id + (placed.within[row.id].map { "(\($0.map(\.id).joined(separator: ",")))" } ?? "") }
    }
    private func known(_ messages: [Wire.Message], chats: [String: [String: Any]] = [:]) throws -> Known {
        var known = Known()
        func chat(_ id: String, _ more: [String: Any]) throws { known.state.apply(.chat(try read(Wire.Chat.self, ["id": id, "bot": "b", "kind": "bot-chat", "n": 1, "title": "", "created": 1, "active": 1, "doing": "nothing"].merging(more) { $1 }))) }
        try chat("c", [:])
        for (id, more) in chats { try chat(id, ["kind": "task", "title": id.uppercased()].merging(more) { $1 }) }
        for message in messages { known.state.apply(.message(message)) }
        return known
    }
    private func job(_ state: String, _ more: [String: Any] = [:]) -> [String: Any] { ["from": "c", "goal": "Find out", "state": state, "used": 1].merging(more) { $1 } }
    private func lines(_ message: Message?) -> [TaskLine] {
        switch message?.kind {
        case .answer(let answer): answer.tasks
        case .task(let line): [line]
        default: []
        }
    }

    @Test(.shows("task.run")) func whatComesWhileAnAnswerIsWrittenNeverStandsBelowIt() throws {
        let during: [String: Any] = ["during": "a"], reminder: [String: Any] = ["kind": "reminder"]
        #expect(look(try person(1), try answer("a", 2, ["t1", "t2"]), try came("t1", 3, [:], during), try came("t2", 4, [:], during)) == ["p", "a(came-t1-3,came-t2-4)"])
        #expect(look(try answer("s", 1, ["t1"]), try person(2), try answer("a", 3), try came("t1", 4, [:], during)) == ["s", "p", "came-t1-4", "a"])
        #expect(look(try person(1), try answer("a", 2), try came("x", 3, reminder, during)) == ["p", "came-x-3", "a"])
        // An older server doesn't say so: by how long the answer's steps took.
        let long: [String: Any] = ["work": ["tools": [], "ms": 50]]
        #expect(look(try answer("b", 1, [], "done", long), try came("x", 40)) == ["came-x-40", "b"])
        #expect(look(try answer("a", 1, ["t1"], "done", long), try came("t1", 40)) == ["a(came-t1-40)"])
        #expect(look(try answer("a", 1, [], "done", ["state": "writing"]), try came("x", 40)) == ["came-x-40", "a"])
        #expect(look(try answer("a", 1, [], "done", ["work": ["tools": [], "ms": Int.max]]), try came("x", 40)) == ["a", "came-x-40"], "a time that can't be is none")
        // That answer isn't here, as at the beginning of what is loaded.
        #expect(look(try came("t1", 3, [:], ["during": "gone"]), try person(4)) == ["came-t1-3", "p"])
    }

    @Test(.shows("task.run", "task.together")) func aTaskHasOneLineInTheAnswerThatStartedIt() throws {
        let a = try answer("a", 1, ["t1", "t2"]), then: [String: Any] = ["then": true], asks: [String: Any] = ["state": "waiting", "why": "person"]
        #expect(look(a, try came("t1", 2, then), try came("t2", 3, then), try message("then", 5, ["card": ["kind": "then"]]), try answer("b", 6)) == ["a(came-t1-2,came-t2-3)", "then", "b"])
        #expect(look(a, try person(2), try came("t1", 3, then)) == ["a(came-t1-3)", "p"])
        // One that needs the person, or that ended without its bot hearing of it, is news.
        #expect(look(a, try came("t1", 2, asks)) == ["a(came-t1-2)"])
        #expect(look(a, try person(2), try came("t1", 3, asks)) == ["a", "p", "came-t1-3"])
        #expect(look(a, try person(2), try came("t1", 3, ["state": "failed"])) == ["a", "p", "came-t1-3"])
        #expect(look(a, try person(2), try came("t1", 3, asks), try came("t1", 4, then)) == ["a(came-t1-4)", "p"])
        // One that the person started themselves.
        #expect(look(try person(1), try came("own", 2)) == ["p", "came-own-2"])
    }

    /// A report stays in its task, and the bot's words are the last thing.
    @Test(.shows("task.run", "task.together")) func aReportStaysInItsTask() throws {
        let all = Talk.messages(of: "c", in: try known([try person(1), try answer("a", 2, ["t1", "t2"]), try came("t1", 3, ["then": true]), try came("t2", 4, ["then": true, "files": [["kind": "made", "file": "f", "name": "plan.md", "size": 5]]]), try message("then", 5, ["card": ["kind": "then"]]), try answer("b", 6)]))
        #expect(all.map(\.id) == ["p", "a", "b"])
        #expect(lines(all[1]).map(\.title) == ["T1", "T2"] && lines(all[1]).allSatisfy { $0.status == .done && $0.text.isEmpty && $0.report.isEmpty })
        #expect(lines(all[1])[1].files.map(\.name) == ["plan.md"])
        // Also of one that no answer here started.
        let own = Talk.messages(of: "c", in: try known([try came("own", 2)]))
        #expect(lines(own.last) == [TaskLine(task: "own", title: "OWN", status: .done)])
    }

    @Test(.shows("task.run")) func oneThatNeedsThePersonShowsItsQuestionUntilItGoesOn() throws {
        let asks = try came("t1", 3, ["state": "waiting", "why": "person"], ["text": "Blue or **green**?"]), failed = try came("t1", 3, ["state": "failed"], ["text": "No way in."])
        let started = try answer("a", 1, ["t1"], "waiting"), all = Talk.messages(of: "c", in: try known([started, asks]))
        #expect(all.map(\.id) == ["a"] && lines(all[0]) == [TaskLine(task: "t1", title: "T1", status: .needsYou, text: "Blue or green?")])
        // The answer that started it can know less than the list of tasks does.
        let on = ["t1": ["task": job("running")]]
        #expect(lines(Talk.messages(of: "c", in: try known([started, asks], chats: on))[0]) == [TaskLine(task: "t1", title: "T1", status: .running)])
        let later = Talk.messages(of: "c", in: try known([started, try person(2), asks], chats: on))
        #expect(later.count == 3 && lines(later[2]) == [TaskLine(task: "t1", title: "T1", status: .running)])
        #expect(lines(Talk.messages(of: "c", in: try known([try answer("a", 1, ["t1"], "failed"), failed]))[0]) == [TaskLine(task: "t1", title: "T1", status: .failed, text: "No way in.")])
        // One that never began can be begun once it has what it needed, and then no reason stands there.
        let never = try answer("a", 1, ["t1"], "failed"), before = try came("t1", 3, ["state": "failed", "why": "before"], ["text": "It needed T2."])
        #expect(lines(Talk.messages(of: "c", in: try known([never, before]))[0]) == [TaskLine(task: "t1", title: "T1", status: .blocked, text: "It needed T2.")])
        let ready = try known([never, before], chats: ["t1": ["task": job("failed", ["why": "before", "can": true])]])
        #expect(lines(Talk.messages(of: "c", in: ready)[0]) == [TaskLine(task: "t1", title: "T1", status: .ready)])
        let beside = Beside(try #require(ready.state.chats["t1"]), of: "c")
        #expect(beside.state == .ready && beside.waitsFor == .toBegin && beside.why == nil && !beside.goesOn)
        // Without the list of tasks, what came later counts.
        func only(_ did: String, _ card: [String: Any], _ text: String = "No way in.") throws -> TaskLine { lines(Talk.messages(of: "c", in: try known([try answer("a", 1, ["t1"], did), try came("t1", 3, card, ["text": text])]))[0])[0] }
        #expect(try only("queued", ["state": "failed"]) == TaskLine(task: "t1", title: "T1", status: .failed, text: "No way in."))
        #expect(try only("running", ["state": "waiting", "why": "person"], "Which?") == TaskLine(task: "t1", title: "T1", status: .needsYou, text: "Which?"))
        #expect(try only("done", ["state": "waiting", "why": "person"]) == TaskLine(task: "t1", title: "T1", status: .done))
        #expect(try only("failed", ["state": "failed", "why": "nothing"], "").text == "It ended without anything to show for it.")
        #expect(try only("partly", ["state": "partly", "why": "unsaid"]).text == "It ended without saying whether all of it is done.")
        // Its question is there before the message with it, and a question is over once it waits for something else.
        func now(_ task: [String: Any], _ messages: Wire.Message...) throws -> TaskLine { try #require(lines(Talk.messages(of: "c", in: try known(messages, chats: ["t1": ["task": task]])).last).first) }
        #expect(try now(job("waiting", ["why": "person", "last": "Which?"]), started) == TaskLine(task: "t1", title: "T1", status: .needsYou, text: "Which?"))
        // It can ask a second time, and the first question was answered.
        #expect(try now(job("waiting", ["why": "person", "last": "Blue or **gr"]), started, asks).text == "Blue or green?")
        #expect(try now(job("waiting", ["why": "person", "last": "How many?"]), started, asks).text == "How many?")
        #expect(try now(job("waiting", ["why": "model"]), asks) == TaskLine(task: "t1", title: "T1", status: .waitsForModel))
        #expect(try now(job("running"), failed) == TaskLine(task: "t1", title: "T1", status: .running), "it was begun again")
        // One that was deleted opens nothing.
        var without = try known([started])
        without.state.apply(.gone(chat: "t1"))
        #expect(lines(Talk.messages(of: "c", in: without)[0])[0].task == nil)
        without.state.apply(.gone(chat: "t2"))
        without.state.apply(.message(try came("t2", 4, ["result": true])))
        #expect(lines(Talk.messages(of: "c", in: without).last) == [TaskLine(title: "T2", status: .done, report: "Report")])
        // It asks for a yes while it runs.
        #expect(lines(Talk.messages(of: "c", in: try known([started], chats: ["t1": ["doing": "asks", "task": job("running")]]))[0])[0].status == .needsApproval)
    }

    /// Nobody else says it there, and the person wanted it there.
    @Test(.shows("schedule.run")) func whatAScheduledTaskFoundIsThereAsAWhole() throws {
        let all = Talk.messages(of: "c", in: try known([try came("t1", 2)], chats: ["t1": ["task": job("done", ["schedule": "s"])]]))
        #expect(lines(all.last) == [TaskLine(task: "t1", title: "T1", status: .done, report: "Report")])
        // The server says it itself, also of one that this phone doesn't know.
        #expect(lines(Talk.messages(of: "c", in: try known([try came("t1", 2, ["result": true])])).last)[0].report == "Report")
        let result = Talk.messages(of: "c", in: try known([try came("t1", 2, ["kind": "result", "state": "partly", "why": "unsaid"])]))
        #expect(lines(result.last) == [TaskLine(task: "t1", title: "T1", status: .partly, text: "It ended without saying whether all of it is done.", report: "Report")])
    }

    @Test(.shows("task.run")) func howTheyAreIsAWordOrTwo() {
        func says(_ state: String, _ why: String? = nil) -> String? { TaskStatus(state: state, why: why)?.words }
        #expect([says("queued"), says("running"), says("done"), says("partly"), says("failed"), says("stopped")] == ["Queued", "Running", "Completed", "Partly completed", "Failed", "Stopped"])
        #expect([says("waiting", "person"), says("waiting", "approval"), says("waiting", "limit"), says("waiting", "model"), says("waiting", "others")] == ["Needs you", "Needs approval", "Out of tokens", "Waiting for the model", "Waiting for other tasks"])
        #expect(says("something-new") == nil)
        // One that never began didn't fail.
        #expect(says("failed", "before") == "Blocked" && TaskStatus(state: "failed", why: "before", can: true)?.words == "Ready to start")
        func line(_ status: TaskStatus) -> TaskLine { TaskLine(title: "T", status: status) }
        #expect(TaskLine.counts([line(.done), line(.running), line(.done), line(.queued)]) == "2 completed, 1 running, 1 waiting")
        #expect(TaskLine.counts([line(.failed), line(.blocked), line(.blocked)]) == "1 failed, 2 blocked")
    }
}
