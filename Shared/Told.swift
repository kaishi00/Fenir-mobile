import CryptoKit
import Foundation

/// What the server tells this phone. Fenir's contract/iphone.json has an example of each kind.
struct Told: Decodable, Equatable {
    struct Asks: Decodable, Equatable {
        let id: String
        /// "command" or "site", which the phone has words for. A newer server may have others.
        let of: String?
        /// In the server's words.
        let title: String
        /// All that a yes would allow.
        let what: String
        let sites: String?
        let may: [String]
    }

    let device: String
    /// Notifications that are no news any more. One that is silent has nothing else.
    let gone: [String]?
    let id: String?
    let chat: String?
    let slot: String?
    let at: Double?
    let bot: String?
    let why: String?
    let preview: String?
    let asks: Asks?
}

/// Where the app's own words come from. iOS can run an extension in the phone's language though the app has another one in
/// iOS's settings, so the app leaves its language where the extension finds it.
struct Wording: @unchecked Sendable {
    var bundle = Bundle.main
    var locale = Locale.current

    static func of(_ language: String?, in bundle: Bundle = .main) -> Wording {
        guard let language, let folder = bundle.path(forResource: language, ofType: "lproj"), let own = Bundle(path: folder) else { return Wording(bundle: bundle) }
        return Wording(bundle: own, locale: Locale(identifier: language))
    }

    private static var shared: UserDefaults? { UserDefaults(suiteName: Keychain.group) }
    static var ofTheApp: Wording { of(shared?.string(forKey: "language")) }
    /// The app does this each time it starts. iOS starts it anew when its language is changed.
    static func leave() { shared?.set(Bundle.main.preferredLocalizations.first, forKey: "language") }

    /// For one that can't be opened, or is of a kind that this app doesn't know. The relay names the same text, for when the extension doesn't run.
    var unopened: String { String(localized: "There is something new.", bundle: bundle, locale: locale) }
    /// What happened, where nothing of the chat is shown.
    func plain(_ why: String?) -> String {
        switch why {
        case "test": String(localized: "Notifications work on this phone.", bundle: bundle, locale: locale)
        case "answered": String(localized: "New answer", bundle: bundle, locale: locale)
        case "reminder": reminder
        case "question": String(localized: "A question waits for you. Open the chat to answer it.", bundle: bundle, locale: locale)
        case "needs-you": String(localized: "There’s no whole answer. Open the chat to go on.", bundle: bundle, locale: locale)
        default: unopened // a kind that only a newer server has
        }
    }
    /// The same in short, above what the server wrote. An answer says itself that it is one.
    func label(_ why: String?) -> String {
        switch why {
        case "reminder": reminder
        case "question": String(localized: "Waits for your answer", bundle: bundle, locale: locale)
        case "needs-you": String(localized: "No whole answer", bundle: bundle, locale: locale)
        default: ""
        }
    }
    func title(_ asks: Told.Asks) -> String {
        switch asks.of {
        case "command": String(localized: "Wants to run a command on Fenir’s computer", bundle: bundle, locale: locale)
        case "site": String(localized: "Wants to run a command that goes online", bundle: bundle, locale: locale)
        default: asks.title
        }
    }
    func reaches(_ sites: String) -> String {
        let all = sites.split(separator: " ").map(String.init).formatted(.list(type: .and, width: .narrow).locale(locale))
        return String(localized: "Reaches \(all)", bundle: bundle, locale: locale)
    }
    private var reminder: String { String(localized: "Reminder // a notification that the person asked for", defaultValue: "Reminder", bundle: bundle, locale: locale) }
}

/// A notification as it stands on the phone, or is about to.
struct Notice: Equatable, Sendable {
    /// What goes with it, for whoever taps it. Only text, since iOS keeps it.
    struct Info: Codable, Equatable, Sendable {
        var device: String
        var id: String
        var chat: String?
        var place: String?
        var at: Double?
        var approval: String?
    }

    /// What iOS calls it.
    var name = ""
    var title: String
    var subtitle = ""
    var body: String
    var info: Info
}

enum Arrival: Equatable {
    /// `old`: a newer one is there already, so it stays and makes no sound again.
    case show(Notice, old: Bool, takeAway: [String])
    case takeAway([String])
    /// It is for someone who was signed in here before, or damaged. It only says that there is something.
    case unreadable

    /// `payload`: what the relay passed on. `standing`: what is on the phone now.
    static func of(_ payload: String?, binding: PhoneBinding?, standing: [Notice], wording: Wording = Wording()) -> Arrival {
        guard let binding, let payload, let sealed = Data(base64Encoded: payload),
              let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: binding.key),
              let plain = try? Sealed.open(sealed, key: key, auth: binding.auth),
              let told = try? JSONDecoder().decode(Told.self, from: plain),
              told.device == binding.device
        else { return .unreadable }
        let gone = Set(told.gone ?? [])
        let takeAway = standing.filter { $0.info.device == told.device && gone.contains($0.info.id) }.map(\.name)
        guard let id = told.id, let bot = told.bot else { return told.gone == nil ? .unreadable : .takeAway(takeAway) }

        let info = Notice.Info(device: told.device, id: id, chat: told.chat, place: told.slot ?? told.chat, at: told.at, approval: nil)
        let newer = standing.first {
            guard let place = info.place, let at = info.at, let its = $0.info.at else { return false }
            return $0.info.device == info.device && $0.info.place == place && its > at && !gone.contains($0.info.id)
        }
        if let newer { return .show(newer, old: true, takeAway: takeAway) }

        var notice = Notice(title: bot, body: told.preview ?? wording.plain(told.why), info: info)
        if told.preview != nil { notice.subtitle = wording.label(told.why) }
        if let asks = told.asks, asks.may.contains("once") {
            notice.subtitle = wording.title(asks)
            notice.body = asks.what
            if let sites = asks.sites { notice.body = wording.reaches(sites) + "\n" + asks.what }
            notice.info.approval = asks.id
        }
        return .show(notice, old: false, takeAway: takeAway)
    }
}
