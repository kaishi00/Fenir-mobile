import Foundation
import Testing
@testable import Fenir

/// What a person sets for a bot and what it remembers, as it goes to Fenir.
@MainActor struct CaringTests {
    private func json(_ change: BotChange) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(change), as: UTF8.self)
    }

    @Test(.shows("bot.make")) func onlyWhatChangedIsSent() throws {
        #expect(try json(BotChange(name: "Kiko")) == #"{"name":"Kiko"}"#)
        #expect(try json(BotChange(instructions: "Cook", was: .init(instructions: ""))) == #"{"instructions":"Cook","was":{"instructions":""}}"#)
        #expect(try json(BotChange(notices: false)) == #"{"notices":false}"#)
    }

    /// Nothing and "that of its chat" are two things.
    @Test(.shows("models.tasks")) func aTasksModelCanBeTakenAway() throws {
        #expect(try json(BotChange(taskModel: .some(nil))) == #"{"taskModel":null}"#)
        #expect(try json(BotChange(taskModel: ModelChoice(account: "a", model: "m"))) == #"{"taskModel":{"account":"a","model":"m"}}"#)
        #expect(try json(BotChange()) == "{}")
    }

    @Test(.shows("models.effort", "models.pins")) func aChoiceHoldsOnlyWhatTheModelHas() {
        let one = Wire.Offered(ref: .init(account: "a", model: "m"), name: "One", accountName: "A", efforts: ["low", "high"], effort: "low", fast: .init(costs: "plan"))
        let plain = Wire.Offered(ref: .init(account: "a", model: "p"), name: "Plain", accountName: "A", efforts: [])
        #expect(one.with(effort: "high", fast: true) == ModelChoice(account: "a", model: "m", effort: "high", fast: true))
        // What it does by itself is no choice, so a change at its provider counts here too.
        #expect(one.with(effort: "low", fast: false) == ModelChoice(account: "a", model: "m"))
        #expect(plain.choice(like: one.with(effort: "high", fast: true)) == ModelChoice(account: "a", model: "p"))
        let models = Wire.Models(models: [one, plain], problems: [], loading: [], pins: [one.with(effort: "high", fast: false)])
        #expect(models.pin(of: one)?.effort == "high" && models.pin(of: plain) == nil && models.name(of: ModelChoice(account: "x", model: "gone")) == "gone")
    }
}
