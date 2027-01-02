import Foundation

extension OwnBot {
    init(_ bot: Wire.Bot, chat: Wire.Chat?) {
        self.init(id: bot.id, name: bot.name, job: bot.instructions ?? "", personality: bot.personality ?? "", model: bot.model, taskModel: bot.taskModel, chatModel: chat?.model, notices: bot.notices ?? true, hasPicture: bot.picture != nil)
    }
}

extension Wire.Bot {
    /// As the person put them, and then the oldest first, so that a new one moves none of the others.
    static func inOrder(_ bots: some Sequence<Wire.Bot>, wanted: [String]? = nil) -> [Wire.Bot] {
        func at(_ bot: Wire.Bot) -> Int { (wanted.map { $0.firstIndex(of: bot.id) } ?? bot.place) ?? .max }
        return bots.sorted { (at($0), $0.created ?? 0, $0.id) < (at($1), $1.created ?? 0, $1.id) }
    }
}

extension Feed: Caring {
    private func id(of chat: String) throws -> String {
        guard let bot = live.known.state.bots.values.first(where: { $0.chat == chat }) else { throw Refused(status: 404, why: String(localized: "This bot isn’t there any more.")) }
        return bot.id
    }

    func change(_ change: BotChange, of bot: String) async throws { try await live.change(bot: id(of: bot), change) }
    func useBotsModel(in chat: String) async throws { try await live.useBotsModel(in: chat) }
    func give(_ picture: OwnPicture, to bot: String) async throws { try await live.give(picture, to: id(of: bot)) }
    func takePicture(from bot: String, id: String) async throws { try await live.takePicture(from: self.id(of: bot), id: id) }

    func loadModels() async throws {
        let models = try await live.ask(Wire.Models.self, "GET", "/v1/models")
        guard household.models != models else { return }
        household.models = models
        modelsCame()
    }
    func pin(_ choice: ModelChoice, _ on: Bool) async throws {
        struct What: Encodable { var model: ModelChoice; var on: Bool }
        household.models?.pins = try await live.ask(Wire.Pins.self, "PUT", "/v1/models/pins", What(model: choice, on: on)).pins
    }

    func memories(of bot: String, words: String, before: String?) async throws -> Wire.Memories {
        var all = URLComponents()
        all.queryItems = [words.isEmpty ? nil : URLQueryItem(name: "words", value: words), before.map { URLQueryItem(name: "before", value: $0) }].compactMap(\.self)
        // A plus is a blank in a query, unless it is written out.
        let asked = (all.percentEncodedQuery ?? "").replacing("+", with: "%2B")
        return try await live.ask(Wire.Memories.self, "GET", "/v1/bots/\(id(of: bot))/memory?\(asked)")
    }
    func remember(_ text: String, id: String, for bot: String) async throws -> Wire.Memory {
        try await live.ask(Wire.OneMemory.self, "POST", "/v1/bots/\(self.id(of: bot))/memory", ["id": id, "text": text]).memory
    }
    func correct(_ memory: String, to text: String, id: String, of bot: String) async throws -> Wire.Memory {
        try await live.ask(Wire.OneMemory.self, "PATCH", "/v1/bots/\(self.id(of: bot))/memory/\(memory)", ["id": id, "text": text]).memory
    }
    func putBack(_ memory: String, of bot: String) async throws { _ = try await live.ask(Anything.self, "POST", "/v1/bots/\(id(of: bot))/memory/\(memory)/undo") }
    func places(of memory: String, of bot: String) async throws -> Wire.ForgetPlaces { try await live.ask(Wire.ForgetPlaces.self, "GET", "/v1/bots/\(id(of: bot))/memory/\(memory)/places") }
    func forget(_ memory: String, keep: [Wire.ForgetPlaces.Place], of bot: String) async throws -> Wire.Forgotten {
        struct Place: Encodable { var message: String; var start: Int; var length: Int }
        let keep = keep.map { Place(message: $0.message, start: $0.start, length: $0.length) }
        return try await live.ask(Wire.Forgotten.self, "DELETE", "/v1/bots/\(id(of: bot))/memory/\(memory)", keep.isEmpty ? nil : ["keep": keep])
    }
    func undoForget(_ forget: String, of bot: String) async throws { _ = try await live.ask(Anything.self, "POST", "/v1/bots/\(id(of: bot))/forgets/\(forget)/undo") }
}
