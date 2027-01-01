import Foundation
import Testing
@testable import Fenir

/// What Fenir's real server said, and what Fenir's own code made of it (scripts/recordings.mjs).
struct Recorded: Decodable {
    struct Ask: Decodable { var method: String; var path: String }
    struct Came: Decodable { var place: String?; var update: Wire.Update }
    struct Step: Decodable {
        var ask: Ask?
        var status: Int?
        var bots: Wire.Bots?
        var chats: Wire.Chats?
        var messages: Wire.Messages?
        var schedules: Wire.Schedules?
        var inbox: Wire.Inbox?
        var schedule: Wire.ScheduleAndAll?
        var updates: [Came]?

        private enum Key: CodingKey { case ask, status, answer, updates }
        init(from decoder: any Decoder) throws {
            let all = try decoder.container(keyedBy: Key.self)
            ask = try all.decodeIfPresent(Ask.self, forKey: .ask)
            status = try all.decodeIfPresent(Int.self, forKey: .status)
            updates = try all.decodeIfPresent([Came].self, forKey: .updates)
            guard let ask, ask.method == "GET", status == 200 else { return }
            if ask.path == "/v1/bots" { bots = try all.decode(Wire.Bots.self, forKey: .answer) }
            if ask.path == "/v1/schedules" { schedules = try all.decode(Wire.Schedules.self, forKey: .answer) }
            if ask.path == "/v1/inbox" { inbox = try all.decode(Wire.Inbox.self, forKey: .answer) }
            if ask.path.hasPrefix("/v1/schedules/") { schedule = try all.decode(Wire.ScheduleAndAll.self, forKey: .answer) }
            if ask.path == "/v1/chats" { chats = try all.decode(Wire.Chats.self, forKey: .answer) }
            if ask.path.wholeMatch(of: /\/v1\/chats\/[^\/?]+\/messages(\?.*)?/) != nil { messages = try all.decode(Wire.Messages.self, forKey: .answer) }
        }
    }
    struct End: Decodable, Equatable {
        var bots: [String: Int]
        var chats: [String: [String]]
        var messages: [String: [[String]]]
        var reload: Set<String>
    }
    var steps: [Step]
    var end: End

    static let all: [String: Recorded] = {
        let file = testFile("recordings")
        return try! JSONDecoder().decode([String: Recorded].self, from: Data(contentsOf: file))
    }()

    /// What an app that does no more than keep up has in the end. `saved`: as if it had been closed after each step.
    func play(saved: Bool = false) throws -> ServerState {
        var state = ServerState()
        for step in steps {
            for came in step.updates ?? [] { state.apply(came.update) }
            for bot in step.bots?.bots ?? [] { state.apply(.bot(bot)) }
            for chat in step.chats?.chats ?? [] { state.apply(.chat(chat)) }
            if let page = step.messages, let path = step.ask?.path { state.loaded(page.messages, of: String(path.split(separator: "/")[2]), latest: !path.contains("before=")) }
            if step.ask?.method == "DELETE", step.ask?.path == "/v1/sign-in" { state = ServerState() }
            if saved {
                let head = try JSONDecoder().decode(ServerState.Head.self, from: JSONEncoder().encode(state.head))
                state = ServerState(head, messages: try JSONDecoder().decode([String: [Wire.Message]].self, from: JSONEncoder().encode(state.messages)))
            }
        }
        return state
    }
}

extension Recorded.End {
    init(_ state: ServerState) {
        bots = state.bots.mapValues(\.n)
        chats = state.chats.mapValues { [String($0.n), $0.doing.rawValue, $0.title] }
        messages = state.messages.mapValues { $0.map { [$0.id, String($0.n), $0.from.rawValue, $0.state?.rawValue ?? "", $0.text] } }
        reload = state.reload
    }
}

struct ServerStateTests {
    @Test(arguments: Recorded.all.keys.sorted()) func endsAsFenirDoes(name: String) throws {
        let recorded = try #require(Recorded.all[name])
        #expect(Recorded.End(try recorded.play()) == recorded.end)
        let saved = try recorded.play(saved: true)
        #expect(saved == (try recorded.play()))
    }

    private func message(_ id: String, n: Int, created: Int = 1, _ text: String, state: Wire.Message.State = .writing) -> Wire.Message {
        Wire.Message(id: id, chat: "c", n: n, created: created, text: text, from: .model, state: state)
    }

    @Test func countsAsJavaScriptDoes() {
        var state = ServerState()
        state.apply(.message(message("m", n: 1, "Hi 😀")))
        state.apply(.text(chat: "c", message: "m", at: 5, text: " there"))
        #expect(state.messages["c"]?.first?.text == "Hi 😀 there")
        // One that was overtaken changes nothing, and one that would leave a hole has the chat loaded again.
        state.apply(.text(chat: "c", message: "m", at: 5, text: " th"))
        #expect(state.messages["c"]?.first?.text == "Hi 😀 there")
        #expect(state.reload.isEmpty)
        state.apply(.text(chat: "c", message: "m", at: 20, text: "!"))
        #expect(state.reload == ["c"])
    }

    @Test func aDeletedChatNeverComesBack() {
        var state = ServerState()
        state.apply(.message(message("m", n: 1, "Hi")))
        state.apply(.gone(chat: "c"))
        state.apply(.message(message("m", n: 2, "Hi again")))
        state.loaded([message("m", n: 2, "Hi again")], of: "c", latest: true)
        #expect(state.messages.isEmpty)
    }

    @Test func aHoleIsNeverShown() {
        var state = ServerState()
        state.loaded([message("a", n: 1, created: 1, "Old")], of: "c", latest: true)
        state.apply(.farBehind(gone: [], bots: []))
        state.loaded([message("y", n: 8, created: 8, "New"), message("z", n: 9, created: 9, "Newer")], of: "c", latest: true)
        #expect(state.messages["c"]?.map(\.id) == ["y", "z"])
        #expect(state.reload.isEmpty)
    }

    @Test func whatOnlyANewerServerKnowsIsSkipped() throws {
        var reader = UpdateReader()
        func sent(_ data: String, place: String = "") -> Data { Data("\(place.isEmpty ? "" : "id: \(place)\n")data: \(data)\n\n".utf8) }
        #expect(reader.read(sent(#"{"kind":"weather","sun":true}"#)) == [])
        #expect(reader.read(sent(#"{"kind":"chat","chat":{"id":"c","kind":"party"}}"#)) == [])
        let chat = #"{"kind":"chat","chat":{"id":"c","bot":"b","kind":"session","n":1,"title":"","model":null,"created":1,"active":1,"doing":"dancing","ended":null,"read":0,"answered":null,"mood":"good"}}"#
        guard case .chat(let read)? = reader.read(sent(chat)).first?.update else { Issue.record("no chat"); return }
        #expect(read.doing == .nothing)
        let message = #"{"kind":"message","message":{"id":"m","chat":"c","n":1,"created":1,"text":"","from":"model","model":{"account":"a","model":"m"},"state":"done","did":[{"kind":"danced"},{"kind":"task","task":"t","title":"Water","state":"done"}]}}"#
        guard case .message(let answer)? = reader.read(sent(message)).first?.update else { Issue.record("no message"); return }
        #expect(answer.did == [.task(.init(task: "t", title: "Water", state: "done"))])
        // One that it should know and can't read has everything loaded again.
        #expect(reader.read(sent(#"{"kind":"chat","chat":{"kind":"session"}}"#, place: "p")) == [.init(place: "p", update: .farBehind(gone: [], bots: []))])
    }

    @Test func updatesComeHoweverTheyAreCut() {
        let all = Data(": still here\n\nid: 7-1\ndata: {\"kind\":\"start\"}\n\ndata: {\"kind\":\"text\",\"chat\":\"c\",\"message\":\"m\",\"at\":0,\"text\":\"Grüße 😀\"}\n\n".utf8)
        for size in 1...all.count {
            var reader = UpdateReader(), found: [UpdateReader.One] = [], rest = all
            while !rest.isEmpty {
                found += reader.read(Data(rest.prefix(size)))
                rest = Data(rest.dropFirst(size))
            }
            #expect(found == [.init(place: "7-1", update: .start), .init(place: nil, update: .text(chat: "c", message: "m", at: 0, text: "Grüße 😀"))])
        }
    }
}
