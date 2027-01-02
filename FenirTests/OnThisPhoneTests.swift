import Foundation
import Testing
import UIKit
import UserNotifications
@testable import Fenir

/// What only iOS itself can show. They share the keychain, so one after the other.
@MainActor @Suite(.serialized, .tags(.notifyIPhone)) struct OnThisPhoneTests {
    @Test(.tags(.householdIsolation)) func signingOutLeavesNothingThatOpensNotifications() throws {
        let notices = Notices.shared, server = URL(string: "https://fenir.example")!
        try notices.signedIn(server: server, secret: "Ana’s secret")
        let ana = try #require(Keychain.binding())
        #expect(ana.secret == "Ana’s secret")
        let hers = try seal(told(ana.device), for: ana)
        #expect(Arrival.of(hers, binding: Keychain.binding(), standing: []) != .unreadable)
        notices.unlockFirst = false
        try notices.signedOut()
        #expect(Keychain.binding() == nil && notices.unlockFirst)
        try notices.signedIn(server: server, secret: "Ben’s secret")
        #expect(Arrival.of(hers, binding: Keychain.binding(), standing: []) == .unreadable)
        try notices.signedOut()
    }

    /// Ana copies what a command printed. Once she is signed out, and also if only Ben's sign-in gets that far, he can't paste it.
    /// What another app put there stays.
    @Test(.tags(.householdIsolation)) func whatWasCopiedGoesWithThePerson() throws {
        let notices = Notices.shared, server = URL(string: "https://fenir.example")!, board = UIPasteboard.general
        defer { board.items = [] }
        try notices.signedIn(server: server, secret: "Ana’s secret")
        Copied.put("Ana’s output")
        #expect(board.string == "Ana’s output")
        try notices.signedOut()
        #expect(!board.hasStrings)
        Copied.put("Ana’s output")
        try notices.signedIn(server: server, secret: "Ben’s secret")
        #expect(!board.hasStrings)
        board.string = "from elsewhere"
        try notices.signedOut()
        #expect(board.string == "from elsewhere")
    }

    /// The next person on a phone that was allowed to tell someone before isn't asked again, so nothing else would do it.
    @Test func whoeverSignsInIsTold() throws {
        let notices = Notices.shared, real = notices.askApple, server = URL(string: "https://fenir.example")!
        defer { notices.askApple = real }
        var asked = 0
        notices.askApple = { asked += 1 }
        try notices.signedIn(server: server, secret: "Ana’s secret")
        try notices.signedOut()
        #expect(asked == 1)
        try notices.signedIn(server: server, secret: "Ben’s secret")
        #expect(asked == 2)
        try notices.signedOut()
        notices.preview = false
        notices.gotNoToken()
        #expect(asked == 2 && notices.state == .off)
        notices.preview = true
    }

    @Test func aRunNeedsAnUnlockedPhoneUnlessThePersonSaidOtherwise() {
        let notices = Notices.shared
        for first in [true, false] {
            notices.unlockFirst = first
            let actions = notices.question.actions.map { "\($0.identifier) \($0.options.contains(.authenticationRequired))" }
            #expect(actions == ["once \(first)", "declined false"])
        }
        notices.unlockFirst = true
    }

    @Test func whatIsShownKeepsWhatATapNeeds() throws {
        var notice = try shown(told())
        notice.info.approval = "a"
        let content = Center.content(notice)
        #expect(content.categoryIdentifier == Center.question && content.threadIdentifier == "c1" && content.sound != nil)
        #expect(Center.read(content, name: notice.name) == notice)
        #expect(Center.content(notice, silent: true).sound == nil)
        #expect(Center.read(UNMutableNotificationContent(), name: "x") == nil)
    }

    /// The extension has to be where iOS looks for it, with the app's own name in front.
    @Test func theExtensionIsInTheApp() throws {
        let extensions = try #require(Bundle.main.builtInPlugInsURL), one = try #require(Bundle(url: extensions.appending(path: "NotificationService.appex")))
        #expect(one.bundleIdentifier == "com.milim.fenir.NotificationService")
    }
}
