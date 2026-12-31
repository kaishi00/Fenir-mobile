import CryptoKit
import Foundation

/// What the server tells this phone. Fenir's contract/iphone.json has an example of each kind.
struct Told: Decodable, Equatable {
    struct Asks: Decodable, Equatable {
        let id: String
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
    /// It is for someone who was signed in here before, or damaged. The words that the relay gave it stay.
    case unreadable

    /// `payload`: what the relay passed on. `standing`: what is on the phone now.
    static func of(_ payload: String?, binding: PhoneBinding?, standing: [Notice]) -> Arrival {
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

        var notice = Notice(title: bot, body: told.preview ?? without(told.why), info: info)
        if let asks = told.asks, asks.may.contains("once") {
            notice.subtitle = asks.title
            notice.body = asks.what
            if let sites = asks.sites { notice.body = String(localized: "Reaches \(sites.split(separator: " ").map(String.init).formatted(.list(type: .and, width: .narrow)))") + "\n" + asks.what }
            notice.info.approval = asks.id
        }
        return .show(notice, old: false, takeAway: takeAway)
    }

    /// The same words as in the web app.
    private static func without(_ why: String?) -> String {
        switch why {
        case "test": String(localized: "Notifications work on this phone.")
        case "answered": String(localized: "New answer")
        case "reminder": String(localized: "Reminder")
        default: String(localized: "There’s no whole answer. Open the chat to go on.")
        }
    }
}
