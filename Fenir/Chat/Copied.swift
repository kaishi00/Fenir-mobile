import UIKit

/// What the person copied here. It goes when they sign out, as all of theirs does, so that nobody after them pastes it.
/// What was copied in another app since is none of Fenir's business and stays.
@MainActor enum Copied {
    /// Only says that it is from here. Looking for it doesn't read what else is there.
    private static let mark = "com.milim.fenir.copied"

    static func put(_ text: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text, mark: Data([1])]])
    }
    static func forget() {
        if UIPasteboard.general.contains(pasteboardTypes: [mark]) { UIPasteboard.general.items = [] }
    }
}
