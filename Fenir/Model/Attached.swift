import Foundation
import UIKit

/// A file at a message, or in the message box.
struct Attached: Equatable, Identifiable, Sendable {
    enum State: Equatable, Sendable {
        /// Some of it is still only on this phone, or on another device.
        case going
        case there
        case failed(String)
        /// It was deleted.
        case gone
    }
    var id: String
    var name: String
    var size: Int?
    /// Of a picture, as it is shown.
    var wide: Int?, high: Int?
    var state = State.there
    /// How much of one in the message box has arrived, of 1.
    var share: Double?

    var isPicture: Bool { wide != nil && high != nil && state != .gone }
    /// A page or a drawing in code could fetch things from elsewhere when it is opened, so it is only ever given on.
    var canBeLookedAt: Bool { !["html", "htm", "xhtml", "svg", "webarchive", "mht", "mhtml"].contains((name as NSString).pathExtension.lowercased()) }
}

/// Files that the person has picked, on their way into the message box. They are copies that belong to the app.
struct Picked: Sendable {
    var file: URL
    var name: String
}

/// The small copy of a picture that models get and every device shows, as Fenir's web app makes it.
struct SmallCopy: Sendable {
    var data: Data
    var wide: Int, high: Int
    static let longest = 1600, largest = 3 << 20
}

/// Where the person picks it from.
enum PickFrom: Sendable { case photos, camera, files }
