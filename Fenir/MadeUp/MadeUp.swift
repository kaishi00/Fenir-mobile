import SwiftUI
import UIKit

/// An example household, in place of a server.
@MainActor enum MadeUp {
    static func household(now: Date, quick: Bool = false) -> Household {
        let nova = bot("Nova", "Everyday and code", "wolf"), scout = bot("Scout", "Research", "diver")
        let atlas = bot("Atlas", "The house", "cabin"), mira = bot("Mira", "Writing", "teapot")
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func answers(_ list: [String]) -> Answers { Answers(list: list, quick: quick) }

        let push = Message.Kind.approval(Approval(title: "Nova wants to send the reconnect fix to GitHub.", about: "The reconnect fix", command: "git push origin reconnect-fix"))
        let quiet = Message.Kind.question(Question(title: "What counts more to you, quiet or cheap?", about: "Heat pumps", choices: ["Quiet", "Cheap"]))
        let pumps = [["Pump", "Heat per kWh", "Noise", "Price"], ["Fjell 8", "3.4", "44 dB", "€11,200"], ["Calora S", "3.1", "52 dB", "€8,900"], ["Nordic A7", "2.9", "49 dB", "€9,800"]]

        return Household(
            isExample: true,
            person: Person(name: "Ana", role: "Household owner"),
            conversations: [
                talk(nova, messages: numbered(longTalk(before: ago(900)) + [
                    (ago(29), .mine(Mine("The app loses its connection when I leave the house. Can you look at it?"))),
                    (ago(5), .answer(Answer(text: "It keeps using the old connection after the Wi-Fi drops. I’ve fixed that and added two tests, and all 32 pass."))),
                    (ago(5), push),
                ]), work: "Making photos smaller", source: answers([
                    "Your morning is free until 11:00. After that it’s the dentist, and then the call with Noor.",
                    "Yes. I’ll do that right after the photos.",
                    "Friday at nine is free. I’ll move it there and write to Noor. If they can’t make it then, there’s another place at half past ten, and I’d take that one before I ask you again.",
                ])),
                talk(scout, messages: numbered([
                    (ago(60), .mine(Mine("Which heat pump fits our house?"))),
                    (ago(43), .answer(Answer(text: "The Fjell 8 is ahead. It does best with radiators, and it’s the quietest.", table: pumps))),
                    (ago(43), quiet),
                ]), work: "Reading noise tests", source: answers([
                    "It runs at 34 dB at night. With the window closed you won’t hear it.",
                    "I found two more tests that say the same. I’ve added them to the comparison.",
                    "The Calora S is 2,300 less, but you’d hear it with the window open.",
                ])),
                talk(atlas, messages: numbered([
                    (ago(131), .answer(Answer(text: "Good morning. The boiler lost half a bar overnight. Look under the radiator valves first, that’s the easiest check.", gauge: Gauge(value: 0.8, normal: 1...2, scale: 0...2.8, unit: "bar, normal is 1 to 2")))),
                ]), hasNews: true, source: answers([
                    "Thanks. I’ll ask again tonight at nine, and then we’ll see whether it still drops.",
                    "The filter was last changed on October 4. It’s due in about two weeks.",
                    "That’s probably it. Put a towel there, and I’ll find you a plumber for tomorrow.",
                ])),
                talk(mira, messages: numbered([
                    (ago(996), .mine(Mine("Make the letter to the landlord shorter."))),
                    (ago(995), .answer(Answer(text: "Dear Mr. Peeters, the heating in the hallway has been out since Monday. Could someone come by this week? Mornings suit us best. Kind regards, Ana"))),
                ]), source: answers([
                    "Here’s a warmer version of the last line: “Thank you for taking care of it so quickly.”",
                    "I’d end on the canoe. It makes people laugh, and then they raise their glasses.",
                    "One: a recipe that only the two of you would understand. Shall I write it out?",
                ])),
            ],
            goingOn: [GoingOn(id: "photos", bot: "Nova", name: "Smaller photos", state: "46 of 120"),
                      GoingOn(id: "pumps", bot: "Scout", name: "Noise tests for heat pumps", state: "Reading")],
            comingUp: [ComingUp(id: "1", when: "21:00", what: "Atlas asks for the boiler reading"),
                       ComingUp(id: "2", when: "7:30", what: "Nova tells you what the day looks like"),
                       ComingUp(id: "3", when: "9:00", what: "Nova reminds you to call the dentist")],
            facts: [
                "Nova": BotFacts(model: "Claude Opus 5.6", memories: 3, tasks: 2, sessions: 1, files: 2),
                "Scout": BotFacts(model: "Claude Opus 5.6", memories: 2, tasks: 1, sessions: 1, files: 2),
                "Atlas": BotFacts(model: "Claude Opus 5.6", memories: 2, files: 1),
                "Mira": BotFacts(model: "Claude Opus 5.6", memories: 2, sessions: 2, files: 2),
            ],
            microphone: MadeUpMicrophone { id in
                let said = ["Nova": "Move the dentist to Friday morning, and tell Noor I’ll be a bit late.",
                            "Scout": "Is there a cheaper one that’s still quiet enough for the bedroom?",
                            "Atlas": "I found a wet spot under the valve in the hallway.",
                            "Mira": "Give me three ideas for Noor’s birthday card."][id] ?? "Good morning."
                return spoken(said, first: quick ? 1 : 450, each: { quick ? 1 : 190 })
            }
        )
    }

    /// A conversation with a bot that isn't there.
    static func talk(_ bot: Bot, messages: [Message], hasNews: Bool = false, work: String? = nil, source: any Answering) -> Conversation {
        let conversation = Conversation(id: bot.id, bot: bot)
        conversation.talk = Simulation(conversation, messages: messages, hasNews: hasNews, work: work, source: source)
        return conversation
    }

    private static func bot(_ name: String, _ role: String, _ drawing: String) -> Bot {
        let face = Bot.Face.drawn(Drawing.named(drawing)!)
        return Bot(id: name, name: name, role: role, face: face, color: face.color)
    }

    private static func numbered(_ list: [(Date, Message.Kind)]) -> [Message] {
        list.enumerated().map { Message(id: String($0.offset + 1), at: $0.element.0, kind: $0.element.1) }
    }

    /// Four hundred messages over six weeks, to scroll through.
    private static func longTalk(before end: Date) -> [(Date, Message.Kind)] {
        let talk = [
            ("What’s on tomorrow?", "The dentist at nine, and nothing after that until the call with Noor at three. If you leave at half past eight, you’ll be there in time, also with rain."),
            ("Remind me to call the dentist tomorrow.", "I’ll remind you at nine."),
            ("Can you look at why the photos on the recipe site load so slowly?", "They’re about 4 MB each, and the page shows them no wider than your hand. I can make a smaller copy of each one and keep the originals. That takes about an hour for all 120, and I’d start with the ones on the front page."),
            ("Do it", "I’ve started. You’ll see the front page get faster first."),
            ("How do I make the server start by itself after the power goes out?", "There’s a setting for it in the computer’s own setup, called Restore on AC power loss. Turn it on, and Fenir starts with the computer. I’ve written the steps into your notes, with a picture of the page you’ll see."),
            ("Thanks!", "You’re welcome."),
            ("Is the backup still running?", "Yes. The last one finished at 3:12 last night, and I tried opening three files from it. All three were fine."),
            ("What did I say about the garden shed?", "You wanted to paint it before the first frost, in the same green as the gate. The tin is in the cellar, on the left."),
        ]
        var list: [(Date, Message.Kind)] = []
        for i in 0..<200 {
            let (said, answered) = talk[i % talk.count]
            // Two at a time, then hours apart.
            let at = end.addingTimeInterval(-Double((199 - i) / 2) * 36_000 - Double((199 - i) % 2) * 240)
            list.append((at, .mine(Mine(said, spokenSeconds: i % 7 == 3 ? 4 : nil))))
            list.append((at.addingTimeInterval(40), .answer(Answer(text: answered))))
        }
        return list
    }

    static func spoken(_ text: String, first: Int, each: @escaping @Sendable () -> Int) -> AsyncStream<String> {
        AsyncStream { stream in
            let task = Task {
                try? await Task.sleep(for: .milliseconds(first))
                for word in text.split(separator: " ") {
                    if Task.isCancelled { break }
                    stream.yield(String(word))
                    try? await Task.sleep(for: .milliseconds(each()))
                }
                stream.finish()
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    @MainActor final class Answers: Answering {
        private let list: [String]
        private let quick: Bool
        private var next = 0

        init(list: [String], quick: Bool) {
            self.list = list
            self.quick = quick
        }

        func answer(to said: String, spoken: Bool, in conversation: String) -> AsyncStream<AnswerPart> {
            let text: String
            var steps: [Step] = []
            switch said {
            case "once": text = "It’s on GitHub now, and the checks have started. I’ll tell you if one of them fails."
            case "Quiet": text = "Then the Fjell 8 stays first. At night it makes about as much noise as a fridge."
            case "Cheap": text = "Then I’d take the Calora S. It’s 2,300 less, but you’d hear it with the window open."
            default:
                text = list[next % list.count]
                if conversation == "Scout", next % list.count == 1 {
                    steps = [Step(kind: .search, purpose: "Looking for independent noise tests", detail: "Fjell 8 noise test night dB"),
                             Step(kind: .read, purpose: "Reading the first test", detail: "Fjell 8 at night, energy-lab.example"),
                             Step(kind: .read, purpose: "Reading a second test, to compare", detail: "Six heat pumps, one bedroom, homes.example")]
                }
                next += 1
            }
            let quick = quick
            return AsyncStream { stream in
                let task = Task { [steps] in
                    for step in steps {
                        try? await Task.sleep(for: .milliseconds(quick ? 1 : 900))
                        stream.yield(.step(step))
                        try? await Task.sleep(for: .milliseconds(quick ? 1 : 1300))
                    }
                    for await word in MadeUp.spoken(text, first: quick ? 5 : steps.isEmpty ? 1100 : 500, each: { quick ? 1 : .random(in: 46...96) }) {
                        stream.yield(.word(word))
                    }
                    stream.finish()
                }
                stream.onTermination = { _ in task.cancel() }
            }
        }
    }
}
