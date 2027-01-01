import CryptoKit
import Foundation
import Testing
import UserNotifications
@testable import Fenir

// Tags are ids of contract/behaviors.ts in Fenir's repository.
extension Tag {
    @Tag static var notifyIPhone: Self
    @Tag static var householdIsolation: Self
}

/// A copy of Fenir's contract/iphone.json, which its server is tested with too.
struct Examples: Decodable {
    struct Phone: Decodable { let p256dh, auth, privateKey: String }
    struct One: Decodable { let name, opens, sealed: String }
    let phone: Phone
    let examples: [One]

    static func read() throws -> Examples {
        let file = try #require(Bundle(for: Here.self).url(forResource: "iphone", withExtension: "json"))
        return try JSONDecoder().decode(Examples.self, from: Data(contentsOf: file))
    }
    subscript(_ name: String) -> One { examples.first { $0.name == name }! }
}
private final class Here {}

func from64(_ text: String) -> Data {
    let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))!
}

/// Seals as the server does, for a phone.
func seal(_ text: String, for binding: PhoneBinding) throws -> String {
    let phone = try P256.KeyAgreement.PrivateKey(rawRepresentation: binding.key).publicKey, mine = P256.KeyAgreement.PrivateKey()
    let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }, own = mine.publicKey.x963Representation
    let both = try mine.sharedSecretFromKeyAgreement(with: phone).hkdfDerivedSymmetricKey(
        using: SHA256.self, salt: binding.auth, sharedInfo: Data("WebPush: info\0".utf8) + phone.x963Representation + own, outputByteCount: 32)
    let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: both, salt: salt, info: Data("Content-Encoding: aes128gcm\0".utf8), outputByteCount: 16)
    let nonce = HKDF<SHA256>.deriveKey(inputKeyMaterial: both, salt: salt, info: Data("Content-Encoding: nonce\0".utf8), outputByteCount: 12)
    let box = try AES.GCM.seal(Data(text.utf8) + [2], using: key, nonce: AES.GCM.Nonce(data: nonce.withUnsafeBytes { Data($0) }))
    return (salt + [0, 0, 16, 0, 65] + own + box.ciphertext + box.tag).base64EncodedString()
}

let ana = PhoneBinding(server: URL(string: "https://fenir.example")!, secret: "Ana’s secret")
func told(_ device: String = ana.device, id: String = "n1", chat: String = "c1", at: Int = 1000, preview: String? = "Tea is ready", more: String = "") -> String {
    #"{"device":"\#(device)","id":"\#(id)","chat":"\#(chat)","slot":null,"at":\#(at),"bot":"Fenir","why":"answered","preview":\#(preview.map { "\"\($0)\"" } ?? "null")\#(more)}"#
}
func shown(_ text: String, binding: PhoneBinding = ana, standing: [Notice] = []) throws -> Notice {
    guard case .show(var notice, _, _) = Arrival.of(try seal(text, for: binding), binding: binding, standing: standing) else { throw Sealed.Broken() }
    notice.name = notice.info.id
    return notice
}
private let question = #","asks":{"id":"5B0F3A52-7A55-4C36-9A3C-0D8A4B8F1C11","of":"command","title":"Fenir wants to run a command.","what":"rm -r old\n# 旧","sites":null,"may":["once","chat"]}"#

/// A bundle with a language that no app has. Its texts are the English ones with "qx" before them.
private struct MadeUpLanguage {
    let bundle: Bundle
    init() throws {
        let texts = [
            "There is something new.", "Notifications work on this phone.", "New answer", "A question waits for you. Open the chat to answer it.", "There’s no whole answer. Open the chat to go on.",
            "Waits for your answer", "No whole answer", "Wants to run a command on Fenir’s computer", "Wants to run a command that goes online", "Reaches %@", "Reminder // a notification that the person asked for",
        ]
        let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).bundle"), folder = place.appending(path: "qx.lproj")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(Dictionary(uniqueKeysWithValues: texts.map { ($0, "qx \($0)") })).write(to: folder.appending(path: "Localizable.strings"))
        bundle = try #require(Bundle(url: place))
    }
}

@Suite(.tags(.notifyIPhone)) struct NoticeTests {
    @Test func opensWhatTheServerSealed() throws {
        let all = try Examples.read(), key = try P256.KeyAgreement.PrivateKey(rawRepresentation: from64(all.phone.privateKey))
        #expect(key.publicKey.x963Representation == from64(all.phone.p256dh))
        for one in all.examples {
            let plain = try Sealed.open(Data(base64Encoded: one.sealed)!, key: key, auth: from64(all.phone.auth))
            #expect(String(decoding: plain, as: UTF8.self) == one.opens)
            _ = try JSONDecoder().decode(Told.self, from: plain)
        }
        let told = try JSONDecoder().decode(Told.self, from: Data(all["question"].opens.utf8))
        #expect(told.asks?.what == "rm -r old\n# 旧" && told.asks?.may == ["once", "chat", "always"])
        #expect(try JSONDecoder().decode(Told.self, from: Data(all["gone"].opens.utf8)).gone?.count == 1)
    }

    @Test func nothingDamagedOpens() throws {
        let good = Data(base64Encoded: try seal(told(), for: ana))!
        for at in [0, 20, 30, 90, good.count - 1] {
            var bad = good
            bad[at] ^= 1
            #expect(Arrival.of(bad.base64EncodedString(), binding: ana, standing: []) == .unreadable)
        }
        for short in [0, 1, 21, 86, 102] { #expect(Arrival.of(good.prefix(short).base64EncodedString(), binding: ana, standing: []) == .unreadable) }
        for none in [nil, "", "no base64!"] { #expect(Arrival.of(none, binding: ana, standing: []) == .unreadable) }
    }

    @Test func showsTheBotAndWhatItWrote() throws {
        let one = try shown(told())
        #expect(one.title == "Fenir" && one.body == "Tea is ready" && one.info.chat == "c1" && one.info.approval == nil)
        #expect(try shown(told(preview: nil)).body == "New answer")
    }

    /// Whoever says yes there sees all that they say yes to.
    @Test func aQuestionShowsItsWholeCommand() throws {
        let one = try shown(told(more: question))
        #expect(one.subtitle == "Wants to run a command on Fenir’s computer" && one.body == "rm -r old\n# 旧")
        #expect(one.info.approval == "5B0F3A52-7A55-4C36-9A3C-0D8A4B8F1C11")
        let site = try shown(told(more: question.replacingOccurrences(of: #""sites":null"#, with: #""sites":"a.example b.example""#)))
        #expect(site.body == "Reaches a.example, b.example\nrm -r old\n# 旧")
        // No button without a yes that counts for this once.
        #expect(try shown(told(more: question.replacingOccurrences(of: #""once","#, with: ""))).info.approval == nil)
    }

    @Test func oneThatComesLateDoesNotCoverANewerOne() throws {
        let newer = try shown(told(id: "n2", at: 2000, preview: "And cake"))
        #expect(Arrival.of(try seal(told(), for: ana), binding: ana, standing: [newer]) == .show(newer, old: true, takeAway: []))
        let other = try shown(told(id: "n3", chat: "c2", at: 3000))
        guard case .show(let one, old: false, _) = Arrival.of(try seal(told(), for: ana), binding: ana, standing: [other]) else { Issue.record("It wasn't shown"); return }
        #expect(one.body == "Tea is ready")
    }

    @Test func whatWasReadElsewhereGoes() throws {
        let standing = [try shown(told()), try shown(told(id: "n2", chat: "c2"))]
        #expect(Arrival.of(try seal(#"{"device":"\#(ana.device)","gone":["n1","n9"]}"#, for: ana), binding: ana, standing: standing) == .takeAway(["n1"]))
        guard case .show(_, _, let names) = Arrival.of(try seal(told(id: "n3", chat: "c3", more: #","gone":["n2"]"#), for: ana), binding: ana, standing: standing) else { Issue.record("It wasn't shown"); return }
        #expect(names == ["n2"])
    }

    /// Told apart in the app's language, whatever the server wrote and whether previews are on. Each text here is one that
    /// only the made-up language has, so one that stayed English fails.
    @Test func everyKindSaysWhatItIsInTheLanguageOfTheApp() throws {
        let app = try MadeUpLanguage(), wording = Wording.of("qx", in: app.bundle)
        func shown(_ name: String, _ change: (String) -> String = { $0 }) throws -> Notice {
            let phone = PhoneBinding(server: ana.server, secret: ""), opens = change(try Examples.read()[name].opens)
            let text = opens.replacingOccurrences(of: "5b0f3a52-7a55-4c36-9a3c-0d8a4b8f1c11", with: phone.device)
            guard case .show(let notice, _, _) = Arrival.of(try seal(text, for: phone), binding: phone, standing: [], wording: wording) else { throw Sealed.Broken() }
            return notice
        }
        let hidden = { (why: String) in try shown("hidden") { $0.replacingOccurrences(of: #""why":"answered""#, with: #""why":"\#(why)""#) }.body }
        // Previews off. All five are different, so a question is never taken for an answer.
        let plain = try ["answered", "needs-you", "reminder", "test"].map(hidden) + [shown("hidden question").body]
        #expect(plain.allSatisfy { $0.hasPrefix("qx ") } && Set(plain).count == 5, "\(plain)")
        #expect(try shown("hidden question").info.approval == nil)
        #expect(try hidden("of a newer server") == "qx There is something new.", "never as something that it isn't")
        // Previews on.
        #expect(try shown("answered").subtitle == "" && shown("answered").body == "Tea is ready 茶")
        let failed = try shown("failed"), asks = try shown("question")
        #expect(failed.subtitle == "qx No whole answer" && failed.body == "No model answered.")
        #expect(asks.subtitle == "qx Wants to run a command on Fenir’s computer" && asks.body == "rm -r old\n# 旧")
        let site = try shown("question") { $0.replacingOccurrences(of: #""of":"command""#, with: #""of":"site""#).replacingOccurrences(of: #""sites":null"#, with: #""sites":"a.example""#) }
        #expect(site.subtitle == "qx Wants to run a command that goes online" && site.body == "qx Reaches a.example\nrm -r old\n# 旧")
        // Not one that can be answered there, so it shows what the server wrote, and what it is.
        let later = try shown("question") { $0.replacingOccurrences(of: #""once","#, with: "") }
        #expect(later.subtitle == "qx Waits for your answer" && later.info.approval == nil)
    }

    @Test func oneThatCannotBeOpenedIsInTheLanguageOfTheAppToo() throws {
        let given = UNMutableNotificationContent()
        given.title = "Fenir"
        given.body = "There is something new."
        let own = Center.unopened(given, .of("qx", in: try MadeUpLanguage().bundle))
        #expect(own.title == "Fenir" && own.body == "qx There is something new.")
        // The relay names this text by its key, and iOS looks it up in the app.
        #expect(Bundle.main.localizedString(forKey: "There is something new.", value: "missing", table: nil) == "There is something new.")
        #expect(Wording.of("no such language").unopened == "There is something new.")
    }

    /// iOS may run the extension in another language than the app, so the app leaves its own for it.
    @MainActor @Test func theExtensionHasTheLanguagesOfTheApp() throws {
        let shared = try #require(UserDefaults(suiteName: Keychain.group)), ask = Notices.shared.askApple
        defer { Notices.shared.askApple = ask }
        Notices.shared.askApple = {}
        shared.removeObject(forKey: "language")
        Notices.shared.start()
        #expect(shared.string(forKey: "language") == Bundle.main.preferredLocalizations.first)
        let folder = try #require(Bundle.main.builtInPlugInsURL), its = try #require(Bundle(url: folder.appending(path: "NotificationService.appex")))
        #expect(Set(its.localizations) == Set(Bundle.main.localizations))
        #expect(its.localizedString(forKey: "There is something new.", value: "missing", table: nil) == "There is something new.")
    }

    /// Ana signed out, Ben signed in on the same phone, and one of hers was still on its way.
    @Test(.tags(.householdIsolation)) func nobodyOpensWhatWasForSomeoneBefore() throws {
        let ben = PhoneBinding(server: ana.server, secret: "Ben’s secret"), hers = try seal(told(), for: ana)
        #expect(ben.device != ana.device && ben.key != ana.key)
        #expect(Arrival.of(hers, binding: ben, standing: []) == .unreadable)
        #expect(Arrival.of(hers, binding: nil, standing: []) == .unreadable)
        // Sealed for him, but naming her phone: it isn't his either, and takes nothing away.
        #expect(Arrival.of(try seal(told(ana.device), for: ben), binding: ben, standing: []) == .unreadable)
        let old = try shown(told())
        #expect(Arrival.of(try seal(#"{"device":"\#(ben.device)","gone":["n1"]}"#, for: ben), binding: ben, standing: [old]) == .takeAway([]))
    }
}

/// What is asked of the server, and what it says.
private final class Server: @unchecked Sendable {
    var asked: [URLRequest] = []
    var answers: [String: (Int, String)] = [:]
    var fails: URLError.Code?
    func household(_ binding: PhoneBinding = ana) -> HomeServer {
        HomeServer(binding: binding) { request in
            self.asked.append(request)
            if let code = self.fails { throw URLError(code) }
            let (status, body) = self.answers["\(request.httpMethod!) \(request.url!.path)"] ?? (404, "{}")
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }
}

@MainActor @Suite(.tags(.notifyIPhone)) struct LockScreenAnswerTests {
    private let path = "POST /v1/approvals/5b0f3a52-7a55-4c36-9a3c-0d8a4b8f1c11"
    private let saved: UserDefaults = { let name = "test-\(UUID())"; return UserDefaults(suiteName: name)! }()

    private func say(_ said: String, _ server: Server, as binding: PhoneBinding? = ana) async throws -> [Notice] {
        var heard: [Notice] = []
        await LockScreenAnswer(saved: saved, device: { binding?.device }) { heard.append($0) }.send(said, to: try shown(told(more: question)), home: binding.map { server.household($0) })
        return heard
    }

    @Test func isSentOnceForThatQuestion() async throws {
        let server = Server()
        server.answers = [path: (200, #"{"approval":{"answer":"once"}}"#)]
        #expect(try await say("once", server).isEmpty)
        #expect(server.asked.count == 1)
        #expect(server.asked[0].httpBody == Data(#"{"answer":"once"}"#.utf8))
        #expect(server.asked[0].value(forHTTPHeaderField: "authorization") == "Bearer Ana’s secret")
    }

    @Test func thePersonHearsWhatElseCameOfIt() async throws {
        for (reply, words) in [((200, #"{"approval":{"answer":"declined"}}"#), "answered before"), ((200, #"{"approval":{"answer":"withdrawn"}}"#), "taken back"), ((401, "{}"), "Not sent"), ((502, ""), "Nobody knows")] {
            let server = Server()
            server.answers = [path: reply]
            let heard = try await say("once", server)
            #expect(heard.count == 1 && heard[0].body.contains(words), "\(reply)")
            #expect(heard[0].info.approval == nil && heard[0].info.chat == "c1")
            #expect(heard[0].info.id != "n1", "it would go together with the question")
            #expect(server.asked.count == 1)
        }
        for (code, words) in [(URLError.Code.cannotConnectToHost, "Not sent"), (.notConnectedToInternet, "Not sent"), (.timedOut, "Nobody knows"), (.networkConnectionLost, "Nobody knows")] {
            let server = Server()
            server.fails = code
            let heard = try await say("once", server)
            #expect(heard.count == 1 && heard[0].body.contains(words), "\(code)")
            #expect(server.asked.count == 1, "it is never sent again by itself")
        }
    }

    @Test(.tags(.householdIsolation)) func oneOnANotificationOfSomeoneBeforeIsNotSent() async throws {
        for binding in [PhoneBinding(server: ana.server, secret: "Ben’s secret"), nil] {
            let server = Server()
            let heard = try await say("once", server, as: binding)
            #expect(heard.count == 1 && heard[0].body.contains("wasn’t sent") && heard[0].title == "Fenir" && heard[0].info.chat == nil)
            #expect(server.asked.isEmpty)
        }
    }

    @Test(.tags(.householdIsolation)) func whatCameOfItIsNotToldToTheNextPerson() async throws {
        for next in [UUID().uuidString, nil] {
            var here: String? = ana.device, heard: [Notice] = []
            let home = HomeServer(binding: ana) { _ in
                await MainActor.run { here = next } // Ana signs out while it is on its way
                throw URLError(.timedOut)
            }
            await LockScreenAnswer(saved: saved, device: { here }) { heard.append($0) }.send("once", to: try shown(told(more: question)), home: home)
            #expect(heard.isEmpty)
        }
    }

    @Test func aSecondAnswerDoesNotHideThatTheFirstIsStillOnItsWay() async throws {
        let first = try shown(told(more: question)), second = try shown(told(more: question.replacingOccurrences(of: "8F1C11", with: "8F1C12")))
        var heard: [Notice] = []
        let answering = LockScreenAnswer(saved: saved, device: { ana.device }) { heard.append($0) }
        let home = HomeServer(binding: ana) { request in
            // While the first waits, the second is answered. Then iOS ends the app, and it starts anew.
            if !request.url!.path.hasSuffix("12") {
                await answering.send("once", to: second, home: HomeServer(binding: ana) { _ in throw URLError(.cannotFindHost) })
                await answering.interrupted()
            }
            throw CancellationError()
        }
        await answering.send("once", to: first, home: home)
        #expect(heard.count == 3 && heard[0].body.contains("Not sent") && heard[1].body.contains("Nobody knows"))
    }

    @Test func oneThatWasInterruptedIsNotForgotten() throws {
        let info = try shown(told(more: question)).info
        let leave = { saved.set(try JSONEncoder().encode(["a": LockScreenAnswer.Pending(info: info, bot: "Fenir")]), forKey: "notices.answering") }
        var heard: [Notice] = []
        var here = ana.device
        let answering = LockScreenAnswer(saved: saved, device: { here }) { heard.append($0) }
        try leave()
        answering.interrupted()
        answering.interrupted()
        #expect(heard.count == 1 && heard[0].body.contains("Nobody knows"))
        try leave()
        here = "Ben’s"
        answering.interrupted()
        #expect(heard.count == 1)
    }
}

@Suite(.tags(.notifyIPhone)) struct RegisteringTests {
    @Test func theRelayLearnsNothingOfTheHousehold() async throws {
        let server = Server(), key = try P256.KeyAgreement.PrivateKey(rawRepresentation: ana.key).publicKey.x963Representation
        server.answers = [
            "GET /v1/notices/relay": (200, #"{"relay":"https://relay.example","publishers":null}"#), "GET /v1/notices/key": (200, #"{"key":"SERVERKEY"}"#),
            "POST /v1/addresses": (201, #"{"endpoint":"https://relay.example/p/x"}"#), "PUT /v1/notices/device": (200, "{}"),
        ]
        #expect(try await server.household().tellHere(token: Data([0x0a, 0xff]), publicKey: key, preview: false))
        let relay = server.asked.filter { $0.url?.host == "relay.example" }
        #expect(relay.count == 1 && relay[0].value(forHTTPHeaderField: "authorization") == nil)
        #expect(try JSONDecoder().decode([String: String].self, from: relay[0].httpBody!) == ["token": "0aff", "key": "SERVERKEY"])
        let put = try #require(JSONSerialization.jsonObject(with: server.asked.last!.httpBody!) as? [String: Any]), address = try #require(put["address"] as? [String: Any])
        #expect(put["id"] as? String == ana.device && put["transport"] as? String == "iphone" && put["preview"] as? Bool == false)
        #expect(address["endpoint"] as? String == "https://relay.example/p/x")
        #expect(address["keys"] as? [String: String] == ["p256dh": base64url(key), "auth": base64url(ana.auth)])
    }

    /// Turned off in the app. That the server doesn't know this phone is as good.
    @Test(arguments: [200, 404]) func theServerStopsTellingThisPhone(status: Int) async throws {
        let server = Server()
        server.answers = ["DELETE /v1/notices/device/\(ana.device)": (status, "{}")]
        try await server.household().forgetHere()
        #expect(server.asked.count == 1)
    }

    @Test func withoutARelayNothingLeavesTheHousehold() async throws {
        let server = Server()
        server.answers = ["GET /v1/notices/relay": (200, #"{"relay":null,"publishers":null}"#)]
        #expect(try await server.household().tellHere(token: Data([1]), publicKey: Data(), preview: true) == false)
        #expect(server.asked.count == 1)
    }
}

@MainActor @Suite struct TappedTests {
    private func notice(_ device: String, _ chat: String? = "c") -> Notice.Info { Notice.Info(device: device, id: "n", chat: chat) }

    @Test(.shows("notify.answer")) func aTapWaitsUntilTheAppCanOpenAChat() {
        let tapped = Tapped()
        var opened: [String] = []
        tapped.tap(notice("ana"), device: "ana")
        tapped.opens = { opened.append($0) }
        #expect(opened == ["c"])
        tapped.opens = { opened.append($0) }
        #expect(opened == ["c"], "only once")
        tapped.tap(notice("ana", nil), device: "ana") // one to try them out is about no chat
        #expect(opened == ["c"])
    }

    @Test(.shows("household.isolation")) func aTapForSomeoneWhoWasHereBeforeOpensNothing() {
        let tapped = Tapped()
        var opened: [String] = []
        tapped.opens = { opened.append($0) }
        tapped.tap(notice("ana"), device: "ben")
        tapped.tap(notice("ana"), device: nil)
        tapped.opens = nil
        tapped.tap(notice("ana"), device: "ana")
        tapped.forget() // she signed out
        tapped.opens = { opened.append($0) }
        #expect(opened.isEmpty)
    }
}
