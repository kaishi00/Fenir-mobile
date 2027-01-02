import Foundation

/// One of the person's chats on their own Fenir: shows what is known of it, and carries out what they do there.
@MainActor final class Talk: Talking {
    let chat: String
    private let live: Live
    private weak var conversation: Conversation?
    /// What else changes when someone looks at it, such as what is unread.
    private let looked: () -> Void
    /// Answers to approvals that are on their way, and what went wrong with one, or with asking again.
    private var saying: Set<String> = []
    private var problems: [String: String] = [:]
    /// Commands that the person wants stopped, by whether they were stopping already: what is asked then is something else.
    private var stopping: [String: Bool] = [:]
    private var plans = Plans()
    private let schedules: Schedules?
    private let models: () -> Wire.Models?
    /// Another one in tests.
    var clock: () -> Date = { .now }

    /// What came of something the person did with a reminder here, until the message itself says so.
    struct Plans {
        /// By message.
        var now: [String: Wire.Schedule] = [:]
        /// Reminders that were put off, and to when. Only this phone says so at the message.
        var again: [String: Date] = [:]
        var done: Set<String> = []
        /// To when one was to be put off when no answer came. It may be, so the same again asks for the same time.
        var lost: [String: (later: PlanAct.Later, at: Date)] = [:]
    }

    init(_ conversation: Conversation, live: Live, schedules: Schedules? = nil, models: @escaping () -> Wire.Models? = { nil }, looked: @escaping () -> Void) {
        chat = conversation.id
        self.conversation = conversation
        self.live = live
        self.schedules = schedules
        self.models = models
        self.looked = looked
    }

    func show(bot: Bot, mine: String? = nil) {
        guard let conversation else { return }
        // Once Fenir has it, or took it back, what was asked is no longer on its way, and can be asked again.
        if !stopping.isEmpty {
            for message in live.known.state.messages[chat] ?? [] {
                for case .command(let it) in message.did where stopping[it.id].map({ $0 != (it.stopping == true) }) == true { stopping[it.id] = nil }
            }
        }
        let all = Self.messages(of: chat, in: live.known, isOffline: live.line.told, saying: saying, problems: problems, plans: plans, stopping: stopping, turning: live.turning, models: models(), bot: bot.name)
        let isLoading = all.isEmpty && live.loading.contains(chat)
        conversation.show(bot: bot, activity: activity(all), hasOlder: live.hasOlder(chat), isLoading: isLoading, isOffline: live.line.told, ways: Self.ways(chat, in: live.known))
        conversation.show(all, mine: mine)
        if let it = live.known.state.chats[chat], it.kind != .botChat, let of = live.known.state.bots[it.bot] { conversation.show(beside: Beside(it, of: of.chat)) }
        showBox()
    }

    /// What is in the message box besides words.
    func showBox() {
        conversation?.show(attached: live.known.uploads.filter { $0.chat == chat && $0.picked?.inBox == true }.map { upload in
            var file = Self.attached(upload)
            // Of a picture, both it and its copy have to arrive.
            let copy = live.known.uploads.first { $0.smallOf == upload.id }
            let share = Double(upload.has + (copy?.has ?? 0)) / Double(max(1, upload.size + (copy?.size ?? 0)))
            if file.state == .going { if share < 1 { file.share = share } else { file.state = .there } }
            return file
        })
    }

    private func activity(_ all: [Message]) -> Activity {
        guard let it = live.known.state.chats[chat] else { return .rests }
        if all.contains(where: \.waitsForPerson) || it.doing == .asks { return .needsYou }
        if let answer = live.known.state.messages[chat]?.last(where: { $0.state == .writing }) {
            if let tool = answer.work?.now?.tool { return .works(Step.Kind(tool: tool).doing) }
            return answer.text.isEmpty ? .thinks : .writes
        }
        switch it.doing {
        case .thinking: return .thinks
        case .writing: return .writes
        case .nothing, .asks: return live.isUnread(it) && conversation?.isOpen != true ? .hasNews : .rests
        }
    }

    /// The last answer that is over is in front of the person.
    func read() {
        if let last = live.known.state.messages[chat]?.last(where: { $0.from != .person && $0.state != .writing }) { live.read(last) }
    }

    // MARK: What the person does

    func send(_ text: String, spokenSeconds: Int?, way: Sending) {
        let (interrupts, queues) = now(way)
        sending { $0.send(text, to: chat, interrupts: interrupts, queues: queues) }
    }
    func say(_ spoken: Spoken, way: Sending) {
        let (interrupts, queues) = now(way)
        sending { $0.say(spoken, to: chat, interrupts: interrupts, queues: queues) }
    }
    /// What a way means right now. Without an answer nothing is interrupted, and nothing waits for a bot that rests.
    private func now(_ way: Sending) -> (interrupts: String?, queues: Bool) {
        switch way {
        case .steer: (nil, false)
        case .interrupt: (Self.writing(in: chat, live.known), false)
        case .queue: (nil, Self.works(chat, in: live.known) || live.known.unsent.contains { $0.chat == chat && $0.how != .refused })
        }
    }
    /// The answer that comes in right now.
    private static func writing(in chat: String, _ known: Known) -> String? { known.state.messages[chat]?.last { $0.state == .writing }?.id }
    /// Whether a message can steer, interrupt or wait. A task works until it has ended, also between two answers, but not
    /// while it waits for what the person says.
    static func works(_ chat: String, in known: Known) -> Bool {
        if writing(in: chat, known) != nil { return true }
        guard let it = known.state.chats[chat] else { return false }
        if it.doing != .nothing { return true }
        return it.task.map { $0.ended == nil && $0.why != "person" } ?? false
    }
    static func ways(_ chat: String, in known: Known) -> [Sending] {
        !works(chat, in: known) ? [] : writing(in: chat, known) == nil ? [.steer, .queue] : Sending.allCases
    }

    func turn(_ message: String, _ act: InQueue.Act) async -> String? {
        func waiting() -> Wire.Waiting? { live.known.state.chats[chat]?.waiting?.first { $0.id == message } }
        guard live.turning[message] == nil, let it = waiting() else { return nil }
        // Without an answer there is nothing to interrupt, also if it ended just now.
        let act = act == .go(.interrupt) && Self.writing(in: chat, live.known) == nil ? .go(.steer) : act
        live.turning[message] = act
        problems[message] = nil
        again()
        defer {
            live.turning[message] = nil
            again()
            live.changed(.messages(chat: chat)) // its page can have been opened anew meanwhile
        }
        do {
            switch act {
            case .go(.interrupt):
                try await live.change(waiting: message, in: chat, to: .interrupt, answer: Self.writing(in: chat, live.known))
            case .go(let way): try await live.change(waiting: message, in: chat, to: way)
            case .send: try await live.change(waiting: message, in: chat, to: .queue)
            case .edit:
                try await live.drop(waiting: message, in: chat, withFiles: false)
                return it.text
            case .remove: try await live.drop(waiting: message, in: chat, withFiles: true)
            }
        } catch let no as Refused {
            problems[message] = no.why
            // It is in the chat by now, where nothing would say why its words didn't come back.
            if act == .edit || act == .remove, waiting() == nil { live.changed(.tooLate) }
        } catch { problems[message] = String(localized: "Fenir can’t be reached. Try again when it’s back.") }
        return nil
    }
    func writeOut(_ spoken: Spoken) { live.writeOut(spoken, for: chat) }

    private func sending(_ f: (Live) -> Void) {
        let before = Set(live.known.unsent.map(\.id))
        // What changes is shown on the way, so the new one is told apart by what was there before.
        sent = { [weak live] in live?.known.unsent.last { !before.contains($0.id) }?.id }
        f(live)
        sent = { nil }
    }
    /// The one that the person is sending right now.
    private(set) var sent: () -> String? = { nil }

    func stop() {
        guard let answer = live.known.state.messages[chat]?.last(where: { $0.state == .writing }) else { return }
        // If it doesn't get there, the answer simply goes on, which everyone sees.
        Task { try? await live.stop(answer.id, in: chat) }
    }

    func decide(_ message: String, _ decision: Decision) {
        guard let id = Self.approval(in: message), saying.insert(message).inserted else { return }
        problems[message] = nil
        again()
        Task {
            do { try await live.answer(id, decision.name) } catch let no as Refused {
                problems[message] = no.why
            } catch { problems[message] = String(localized: "Fenir can’t be reached. Try again when it’s back. The first answer counts.") }
            saying.remove(message)
            again()
        }
    }

    func askAgain(_ message: String) {
        guard saying.insert(message).inserted else { return }
        problems[message] = nil
        Task {
            do { try await live.again(message, in: chat) } catch let no as Refused {
                problems[message] = no.why
            } catch { problems[message] = String(localized: "Fenir can’t be reached. Try again when it’s back.") }
            saying.remove(message)
            again()
        }
    }

    func stop(command id: String, of message: String) {
        guard let it = command(id, of: message), !it.isOver, it.canStop, stopping[id] != it.isStopping else { return }
        stopping[id] = it.isStopping
        problems[id] = nil
        again()
        Task {
            // That it stopped comes with the updates, and until then it is stopping here.
            do { try await live.stop(command: id, in: chat, wait: !it.isStopping) } catch {
                // It got there all the same, or the person asked for something else since.
                guard stopping[id] == it.isStopping, command(id, of: message)?.isStopping == it.isStopping else { return }
                stopping[id] = nil
                problems[id] = (error as? Refused)?.why ?? String(localized: "Fenir can’t be reached, so the command may go on. Try again when it’s back.")
            }
            again()
        }
    }
    private func command(_ id: String, of message: String) -> Ran? {
        live.known.state.messages[chat]?.first { $0.id == message }?.did.lazy.compactMap { if case .command(let it) = $0, it.id == id { Ran(it) } else { nil } }.first
    }
    func output(of command: String) async throws -> URL { try await live.output(of: command, in: chat) }
    func hasRun() async throws -> Bool { try await live.hasRun(chat) }
    func clearFiles() async throws { try await live.clearFiles(of: chat) }

    func plan(_ message: String, _ act: PlanAct) {
        guard let schedules, !saying.contains(message) else { return }
        let parts = message.split(separator: "/").map(String.init), there = live.known.state.messages[chat]?.first { $0.id == parts.first }
        let did: () async throws -> Void
        switch act {
        case .agree, .undo:
            guard parts.count == 2, let given = there?.did.lazy.compactMap({ if case .schedule(let it) = $0, it.schedule.id == parts[1] { it.schedule } else { nil } }).first else { return }
            let it = Self.latest(given, plans.now[message])
            did = { [weak self] in
                let now = if case .agree(let yes) = act { try await schedules.answer(it, yes) } else { try await schedules.undo(it) }
                self?.plans.now[message] = now
            }
        case .done, .later:
            guard let card = there?.card, let id = card.schedule, let due = card.due else { return }
            did = { [weak self] in
                if case .later(let later) = act {
                    let now = self?.clock() ?? .now, lost = self?.plans.lost[message], at = lost.flatMap { $0.later == later && $0.at > now ? $0.at : nil } ?? later.from(now)
                    self?.plans.lost[message] = (later, at)
                    do { try await schedules.putOff(id, to: at) } catch let no as Refused {
                        self?.plans.lost[message] = nil
                        throw no
                    }
                    self?.plans.lost[message] = nil
                    self?.plans.again[message] = at
                } else {
                    try await schedules.done(id, due: due)
                    self?.plans.done.insert(message)
                }
            }
        }
        saying.insert(message)
        problems[message] = nil
        again()
        Task {
            do { try await did() } catch is CancellationError {} catch { problems[message] = error.inWords }
            saying.remove(message)
            again()
        }
    }
    private static func latest(_ given: Wire.Schedule, _ here: Wire.Schedule?) -> Wire.Schedule { here.map { $0.version > given.version ? $0 : given } ?? given } // how it goes on comes with the message, in the same version

    func goOnWithoutWords(_ message: String) {
        let there = live.known.state.messages[chat]?.first { $0.id == message }?.files ?? live.known.state.chats[chat]?.waiting?.first { $0.id == message }?.files
        // What comes of it shows at the message. If it doesn't get there, that goes on waiting.
        for file in there ?? [] where file.voice == true && file.heard?.state == "waits" { if let id = file.id { Task { try? await live.goOnWithoutWords(id) } } }
    }

    func tryAgain(_ message: String) { live.tryAgain(message) }
    func takeBack(_ message: String) -> String? { live.takeBack(message) }
    func attach(_ picked: [Picked]) async -> [String] { await live.attach(picked, to: chat) }
    func detach(_ file: String) { live.detach(file) }
    func picture(_ file: String) async -> Data? { await live.shown(file) }
    func whole(_ file: Attached) async throws -> URL { try await live.whole(file) }
    func loadOlder() { live.loadOlder(chat) }
    func looked(_ isOpen: Bool) { looked() }

    private func again() { if let conversation { show(bot: conversation.bot) } }

    // MARK: How it looks

    private static func name(_ message: String, _ approval: String) -> String { "\(message)/\(approval)" }
    private static func approval(in name: String) -> String? { name.split(separator: "/").dropFirst().first.map(String.init) }

    private static func date(_ time: Int) -> Date { Date(timeIntervalSince1970: Double(time) / 1000) }

    /// The chat as its transcript shows it: what the server has, then what waits there, then what isn't there yet.
    static func messages(of chat: String, in known: Known, isOffline: Bool = false, saying: Set<String> = [], problems: [String: String] = [:], plans: Plans = Plans(), stopping: [String: Bool] = [:], turning: [String: InQueue.Act] = [:], models: Wire.Models? = nil, bot: String = "Fenir", now: Int = Live.now()) -> [Message] {
        let there = known.state.messages[chat] ?? [], waiting = known.state.chats[chat]?.waiting ?? []
        var all: [Message] = []
        let placed = Placed(there)
        for message in placed.rows {
            let at = date(message.created)
            switch message.from {
            case .person:
                all.append(Message(id: message.id, at: at, kind: .mine(mine(message.text, message.files))))
            case .fenir:
                if let card = message.card, card.kind == "reminder" {
                    all.append(Message(id: message.id, at: at, kind: .reminder(reminder(message, card, plans, isSaying: saying.contains(message.id), problem: problems[message.id], now: now))))
                } else if let card = message.card, card.kind == "task" {
                    all.append(Message(id: message.id, at: at, kind: .task(TaskLine(message, card, in: known))))
                } else if let card = message.card, card.kind == "result" {
                    all.append(Message(id: message.id, at: at, kind: .task(TaskLine(result: message, card, in: known))))
                } else if let note = note(message) { all.append(Message(id: message.id, at: at, kind: .note(note))) }
            case .model:
                let isLast = message.id == there.last?.id && waiting.isEmpty
                var answer = answer(message, isLast: isLast && !saying.contains(message.id), problem: problems[message.id])
                for case .task(let it) in message.did { answer.tasks.append(TaskLine(it, came: placed.within[message.id] ?? [], in: known)) }
                for case .command(let it) in message.did { answer.commands.append(Ran(it, asked: stopping[it.id], problem: problems[it.id])) }
                if answer.state != .done || !answer.commands.isEmpty || !answer.text.isEmpty || answer.end != nil || !answer.files.isEmpty || !answer.steps.isEmpty || !answer.tasks.isEmpty {
                    all.append(Message(id: message.id, at: at, kind: .answer(answer)))
                }
                for case .approval(let asked) in message.did {
                    let id = name(message.id, asked.id)
                    all.append(Message(id: id, at: at, kind: approval(asked, in: known, isSaying: saying.contains(id), problem: problems[id])))
                }
                for case .schedule(let it) in message.did {
                    let id = name(message.id, it.schedule.id)
                    all.append(Message(id: id, at: at, kind: .planning(Planning(schedule: latest(it.schedule, plans.now[id]), models: models, bot: bot, isSaying: saying.contains(id), problem: problems[id]))))
                }
            }
        }
        let has = Set(there.map(\.id))
        let ways = ways(chat, in: known)
        for message in waiting where !has.contains(message.id) {
            let isHeld = message.held == true, steers = message.how == "steer" && !isHeld
            // What nothing is left of can only go away. Files can't go back into the message box yet.
            let isEmpty = message.text.isEmpty && message.files?.allSatisfy { $0.state == "gone" || $0.state == "failed" } != false
            let turn = InQueue(steers: steers, isHeld: isHeld && !isEmpty, ways: isEmpty ? [] : ways.filter { $0 != (steers ? .steer : .queue) }, canEdit: !message.text.isEmpty && message.files?.isEmpty != false, isEmpty: isEmpty, doing: turning[message.id], problem: problems[message.id])
            all.append(Message(id: message.id, at: date(message.created), kind: .mine(mine(message.text, message.files, .queued(turn)))))
        }
        let waits = Set(waiting.map(\.id))
        for one in known.unsent where one.chat == chat && !has.contains(one.id) && !waits.contains(one.id) {
            let state: Mine.State = switch one.how {
            case .waiting: isOffline ? .waits : now - one.created < Live.soon ? .leaving : .behind
            case .sending: isOffline ? .unsure : now - one.created < Live.soon ? .leaving : .sending
            case .unsure: .unsure
            case .refused: .refused(one.why ?? String(localized: "Fenir didn’t take this."))
            }
            all.append(Message(id: one.id, at: date(one.created), kind: .mine(Mine(one.text, voice: one.spoken.map { _ in .waits(nil) }, files: (one.files ?? []).compactMap { id in known.uploads.first { $0.id == id }.map(attached) }, state: state))))
        }
        return all
    }

    private static func attached(_ upload: Upload) -> Attached {
        Attached(id: upload.id, name: upload.name, size: upload.size, wide: upload.picked?.wide, high: upload.picked?.high, state: upload.picked?.problem.map { .failed($0) } ?? .going)
    }
    nonisolated static func attached(_ made: Wire.Did.Made) -> Attached {
        Attached(id: made.file, name: made.name ?? String(localized: "A file that was deleted"), size: made.size, state: made.name == nil ? .gone : .there)
    }
    private static func attached(_ file: Wire.File) -> Attached {
        let state: Attached.State = switch file.state {
        case "failed": .failed(file.problem ?? String(localized: "Fenir can’t use this file."))
        case "gone": .gone
        case "arriving": .going
        default: .there
        }
        return Attached(id: file.id ?? "", name: file.name, size: file.size, wide: file.wide, high: file.high, state: file.id == nil ? .gone : state)
    }

    private static func mine(_ text: String, _ files: [Wire.File]?, _ state: Mine.State = .sent) -> Mine {
        let files = files ?? [], said = files.first { $0.voice == true }
        let voice: Mine.Voice? = said.map { said in
            if said.state == "failed" { return .failed(said.problem ?? String(localized: "Fenir couldn’t use this recording.")) }
            return switch said.heard?.state {
            case "done": .done
            case "none": .nobody
            case "failed": .failed(said.heard?.problem ?? String(localized: "What you said couldn’t be written out."))
            // Without anything about it, it is either on its way or nobody writes anything out here.
            case nil where said.state == "ready": .failed(String(localized: "Nothing is written out on this Fenir."))
            default: .waits(said.heard?.through)
            }
        }
        return Mine(text, voice: voice, files: files.filter { $0.voice != true }.map(attached), state: state)
    }

    private static func answer(_ message: Wire.Message, isLast: Bool, problem: String?) -> Answer {
        let isWriting = message.state == .writing
        var answer = Answer(text: message.text, state: !isWriting ? .done : message.text.isEmpty ? .thinking : .writing)
        if let work = message.work {
            answer.steps = work.tools.flatMap { tool in Array(repeating: Step(tool: tool.tool, of: nil), count: max(0, tool.times)) }
            answer.isBetweenSteps = true
            if let now = work.now, let tool = now.tool {
                // It is counted among them already, or it will be.
                if let at = answer.steps.lastIndex(of: Step(tool: tool, of: nil)) { answer.steps.remove(at: at) }
                answer.steps.append(Step(tool: tool, of: now.of))
                answer.isBetweenSteps = false
            }
            if !isWriting || !message.text.isEmpty, work.ms >= 500 { answer.workedSeconds = max(1, Int((Double(work.ms) / 1000).rounded())) }
        }
        if isWriting {
            if let why = message.problem {
                let soon = message.until.map { $0 < Live.now() + 60_000 } ?? true
                answer.waitsFor = soon ? String(localized: "\(why) It tries again in a moment.") : String(localized: "\(why) It tries again at \(TranscriptTime.of(date(message.until ?? 0))).")
            }
            return answer
        }
        for case .made(let made) in message.did { answer.files.append(attached(made)) }
        let isEmpty = message.text.isEmpty
        switch message.state {
        case .stopped:
            answer.end = .init(title: isEmpty ? String(localized: "Stopped before it wrote anything.") : String(localized: "Stopped. What was written stays."), canAskAgain: isLast)
        case .interrupted:
            answer.end = .init(title: String(localized: "The answer was cut off."), why: isEmpty ? String(localized: "Nothing is asked again unless you say so.") : String(localized: "What arrived is saved. Nothing is asked again unless you say so."), canAskAgain: isLast)
        case .failed:
            answer.end = .init(title: String(localized: "There’s no answer."), why: message.problem ?? String(localized: "Your message is saved."), canAskAgain: isLast)
        case .tooLong:
            answer.end = .init(title: String(localized: "The answer reached the longest this model can write."))
        case .writing, .done, .steered, nil: break
        }
        if let problem { answer.end?.why = problem }
        return answer
    }

    private static func approval(_ asked: Wire.Did.Approval, in known: Known, isSaying: Bool, problem: String?) -> Message.Kind {
        let of = Approval.Of(rawValue: asked.of) ?? .unknown
        var approval = Approval(title: asked.title, about: "", command: asked.command ?? (of == .command ? asked.value : nil), of: of, may: asked.may.compactMap { Decision(name: $0) },
                                giver: asked.giver.map { known.state.bots[$0]?.name ?? String(localized: "the other bot") }, isSaying: isSaying, problem: problem)
        if asked.answer != "open" {
            let answer = Decision(name: asked.answer)
            return .decided(Decided(title: asked.title, words: approval.said(answer), allowed: answer != nil && answer != .declined))
        }
        switch of {
        case .command:
            approval.more = asked.boxed != true ? String(localized: "It can do all that your own account on that computer can.")
                : asked.web == true ? String(localized: "It changes only its own folder. What it finds can go out to any site.") : String(localized: "It changes only its own folder, and reaches only the sites above, if any.")
        case .site:
            let sites = asked.value.split(whereSeparator: \.isWhitespace).map(String.init)
            if sites.isEmpty {
                approval.may = []
                approval.more = String(localized: "This app can’t show which site it is. Look at it in Fenir’s web app.")
            } else if asked.web == true { approval.more = String(localized: "It reaches \(sites.formatted(.list(type: .and))). What it finds there can go out to any site.") } else { approval.more = String(localized: "It reaches \(sites.formatted(.list(type: .and))).") }
        case .file:
            // The site, the file's ID and its name. Without all of them nobody knows what a yes would be for.
            let parts = asked.value.split(separator: " ", maxSplits: 2).map(String.init)
            // Two files can have the same name.
            if parts.count == 3, !parts[2].allSatisfy(\.isWhitespace) { approval.more = String(localized: "\(parts[0]) gets “\(parts[2])”, which Fenir knows as file \(parts[1]). You didn’t send or name this file here, so it asks.") } else {
                approval.may = []
                approval.more = String(localized: "This app can’t show which file it is. Look at it in Fenir’s web app.")
            }
        case .doubt: approval.more = String(localized: "Look first, if doing it twice would do harm.")
        case .resume: approval.more = String(localized: "Only you can let it go on.")
        case .machine: approval.more = String(localized: "It can do all that the account there can.")
        case .push: approval.more = String(localized: "It goes to \(asked.value). Others who can see that repository will see it. If you always allow it, that counts for pull requests there too.")
        case .merge: approval.more = String(localized: "It’s for exactly the changes that there are now.")
        case .repository:
            approval.command = asked.value
            approval.more = String(localized: "You didn’t write this folder or address here, so it asks. Your bots can then work in copies of it.")
        case .access: approval.more = String(localized: "It counts for everyone here, and nobody gets in without signing in.")
        case .browser: approval.more = String(localized: "You are asked only once for these two.")
        case .atBrowser: approval.more = String(localized: "This app can’t show its browser yet, so do it in Fenir’s web app. The browser is yours until then, and nothing you type is read. It waits for as long as you need.")
        case .older: approval.more = String(localized: "The newest is at \(asked.value). What changed there since then would be missing. Until you say so, it waits and keeps trying.")
        case .unknown:
            // Nobody says yes to something that they can't see.
            approval.may = []
            approval.more = String(localized: "This app can’t show what it’s about. Look at it in Fenir’s web app.")
        }
        return .approval(approval)
    }

    private static func reminder(_ message: Wire.Message, _ card: Wire.Card, _ plans: Plans, isSaying: Bool, problem: String?, now: Int) -> Reminder {
        var it = Reminder(words: message.text, isDone: card.done != nil || plans.done.contains(message.id), again: plans.again[message.id].flatMap { $0 > date(now) ? $0 : nil }, schedule: card.schedule, isSaying: isSaying, problem: problem)
        it.isFresh = now - message.created < 24 * 3_600_000
        // It came later than it was meant to, and not because the person put it off.
        if let due = card.due, let zone = card.zone, card.again != true, message.created - due > 120_000 {
            let when = PlanTime.moment(date(due), in: PlanTime.zone(zone), now: date(now)), whose = PlanTime.name(zone)
            it.late = switch card.more ?? 0 {
            case 0: String(localized: "It was meant for \(when), \(whose), but Fenir was off.")
            case 1: String(localized: "It was meant for \(when), \(whose), but Fenir was off. One time before it was left out.")
            case let more: String(localized: "It was meant for \(when), \(whose), but Fenir was off. \(more) times before it were left out.")
            }
        }
        return it
    }

    /// What is only there for the bot, and what only a newer Fenir says, isn't shown.
    private static func note(_ message: Wire.Message) -> Note? {
        guard let card = message.card else { return nil }
        func note(_ title: String, _ about: String? = nil) -> Note { Note(task: card.task, title: title, about: about, text: message.text) }
        switch card.kind {
        case "goal": return note(String(localized: "The task"))
        case "told": return note(String(localized: "Passed on from the chat"))
        case "limit": return note(String(localized: "About its tasks"))
        case "back": return Note(title: String(localized: "You gave the browser back"), about: nil, text: "")
        case "finding": return note(card.title ?? "", String(localized: "It found something:"))
        case "question": return note(card.title ?? "", String(localized: "It asks this task:"))
        case "answer": return note(card.title ?? "", String(localized: "It answers this task:"))
        default: return nil
        }
    }
}

extension Ran {
    /// `asked`: the person wants it stopped, and whether it was stopping already when they said so.
    init(_ it: Wire.Did.Command, asked: Bool? = nil, problem: String? = nil) {
        let state: State = switch it.state {
        case "waiting": .waiting
        case "running": .running
        // Without its number nobody can say that it went well.
        case "ended": it.code.map(State.ended) ?? .unknown
        case "stopped": .stopped
        case "refused": .refused
        case "unknown": .unknown
        default: .other
        }
        self.init(id: it.id, text: it.text, state: state, machine: it.machine, isBoxed: it.boxed, sites: it.sites ?? [], anySite: it.web == true, why: it.why)
        output = it.output.map { Output(head: $0.head, tail: $0.tail, bytes: $0.bytes) }
        rest = it.rest == "saved" ? .saved : it.rest == "lost" ? .lost : nil
        isStopping = it.stopping == true
        guard !isOver else { return }
        isAsked = asked == isStopping
        self.problem = problem
    }
}

extension Step.Kind {
    /// By the server's names. One that only a newer server has is just a tool.
    init(tool: String) {
        self = switch tool {
        case "search_web", "web_search": .search
        case "read": .read
        case "run": .run
        case "browser": .browse
        case "search_memory": .recall
        default: .other
        }
    }
}

extension Step {
    /// `of`: what exactly it was for, which the server says only while it happens.
    init(tool: String, of: String?) {
        let kind = Kind(tool: tool)
        let purpose = switch kind {
        case .search: String(localized: "Searching the web")
        case .read: String(localized: "Reading what it found")
        case .run: String(localized: "Running a command")
        case .browse: String(localized: "Using its browser")
        case .recall: String(localized: "Looking into its memory")
        case .other: String(localized: "Using a tool")
        }
        self.init(kind: kind, purpose: purpose, detail: of ?? "")
    }
}

/// A day and time as a transcript says it.
enum TranscriptTime {
    static func of(_ date: Date) -> String { formatter.string(from: date) }
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}
