import Foundation

typealias ModelChoice = Wire.Choice

/// What the person set for one of their bots.
struct OwnBot: Equatable, Sendable {
    /// As the server knows it. Everywhere else a bot goes by its chat.
    var id: String
    var name: String
    /// What it is for.
    var job: String
    var personality: String
    var model: ModelChoice?
    /// Nil: that of the chat a task belongs to.
    var taskModel: ModelChoice?
    /// The one that was chosen only for its Bot Chat.
    var chatModel: ModelChoice?
    /// It keeps what it notices, and not only what it is asked to.
    var notices: Bool
    /// Its face is a picture that the person gave it.
    var hasPicture = false
}

/// What changes of one. Only that is sent.
struct BotChange: Encodable, Equatable, Sendable {
    struct Was: Encodable, Equatable, Sendable { var personality: String?; var instructions: String? }
    var name: String?
    var instructions: String?
    var personality: String?
    var model: ModelChoice?
    /// Something inside nothing takes it away.
    var taskModel: ModelChoice??
    var notices: Bool?
    /// The texts as they were when the person began, so that what another device wrote meanwhile isn't lost.
    var was: Was?

    private enum Key: CodingKey { case name, instructions, personality, model, taskModel, notices, was }
    func encode(to encoder: any Encoder) throws {
        var all = encoder.container(keyedBy: Key.self)
        try all.encodeIfPresent(name, forKey: .name)
        try all.encodeIfPresent(instructions, forKey: .instructions)
        try all.encodeIfPresent(personality, forKey: .personality)
        try all.encodeIfPresent(model, forKey: .model)
        if let taskModel { try all.encode(taskModel, forKey: .taskModel) }
        try all.encodeIfPresent(notices, forKey: .notices)
        try all.encodeIfPresent(was, forKey: .was)
    }
}

extension Wire.Models {
    func offered(_ choice: ModelChoice?) -> Wire.Offered? { choice.flatMap { choice in models.first { $0.isSame(choice) } } }
    func name(of choice: ModelChoice) -> String { offered(choice)?.name ?? choice.model }
    func pin(of offered: Wire.Offered) -> ModelChoice? { pins.first(where: offered.isSame) }
}

extension Wire.Offered {
    /// A newer Fenir may know others.
    static func name(_ effort: String) -> String {
        switch effort {
        case "off": String(localized: .effortOff)
        case "minimal": String(localized: .effortMinimal)
        case "low": String(localized: .effortLow)
        case "medium": String(localized: .effortMedium)
        case "high": String(localized: .effortHigh)
        case "xhigh": String(localized: "Extra high")
        case "max": String(localized: .effortMost)
        default: effort
        }
    }
    func isSame(_ choice: ModelChoice) -> Bool { ref.account == choice.account && ref.model == choice.model }
    /// This model, with what it can do of what was chosen for it or another one before.
    func choice(like before: ModelChoice? = nil) -> ModelChoice {
        ModelChoice(account: ref.account, model: ref.model, effort: before?.effort.flatMap { efforts.contains($0) ? $0 : nil }, fast: before?.fast == true && fast != nil ? true : nil)
    }
    /// Choosing what it does by itself isn't a choice: if its provider changes that one day, the bot goes along.
    func with(effort: String?, fast isFast: Bool) -> ModelChoice {
        ModelChoice(account: ref.account, model: ref.model, effort: effort == self.effort ? nil : effort, fast: isFast && fast != nil ? true : nil)
    }
}

/// Reads and changes what belongs to a person's bots. `bot`: its chat. Errors are sentences to show.
@MainActor protocol Caring: AnyObject {
    func change(_ change: BotChange, of bot: String) async throws
    func give(_ picture: OwnPicture, to bot: String) async throws
    /// It has a drawn face again. With the same ID it is done once, however often that is asked.
    func takePicture(from bot: String, id: String) async throws
    /// Its chat goes by the bot's model again.
    func useBotsModel(in chat: String) async throws
    /// The bots as the person wants them, by their chats.
    func order(_ chats: [String]) async throws
    /// They come into the household, and again whenever they change.
    func loadModels() async throws
    func pin(_ choice: ModelChoice, _ on: Bool) async throws

    /// `words`: what to look for. `before`: where the page before ended.
    func memories(of bot: String, words: String, before: String?) async throws -> Wire.Memories
    /// With the same ID it is saved once, however often that is asked.
    func remember(_ text: String, id: String, for bot: String) async throws -> Wire.Memory
    func correct(_ memory: String, to text: String, id: String, of bot: String) async throws -> Wire.Memory
    /// What it was before holds again.
    func putBack(_ memory: String, of bot: String) async throws
    /// Where else the bot has it from.
    func places(of memory: String, of bot: String) async throws -> Wire.ForgetPlaces
    func forget(_ memory: String, keep: [Wire.ForgetPlaces.Place], of bot: String) async throws -> Wire.Forgotten
    func undoForget(_ forget: String, of bot: String) async throws
}
