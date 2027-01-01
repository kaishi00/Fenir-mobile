import XCTest

/// A finger on the real app. Each step leaves a picture in the results, to look at.
@MainActor final class FeelTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-example"]
        app.launch()
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func face(_ name: String) -> XCUIElement { app.buttons["face-\(name)"] }
    private var isHome: Bool { app.buttons["settings"].isHittable }
    private var box: XCUIElement { app.descendants(matching: .any)["message-box"].firstMatch }

    private func wait(_ what: String, _ check: @escaping @MainActor () -> Bool) {
        let met = expectation(for: NSPredicate { _, _ in MainActor.assumeIsolated { check() } }, evaluatedWith: nil)
        // On a busy Mac a single look at the app can take many seconds. Only a failure takes this long.
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: 40), .completed, what)
    }

    private func drag(from: CGVector, to: CGVector, slowly: Bool = false) {
        app.coordinate(withNormalizedOffset: from).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: to),
                                                          withVelocity: slowly ? 200 : 900, thenHoldForDuration: slowly ? 0.4 : 0)
    }

    func testGoingInAndOut() {
        XCTAssert(face("Nova").waitForExistence(timeout: 20))
        XCTAssert(isHome)
        picture("1 Home")
        face("Atlas").tap()
        wait("the chat covers Home") { !self.isHome }
        sleep(1)
        picture("2 Atlas")
        drag(from: CGVector(dx: 0.3, dy: 0.5), to: CGVector(dx: 0.5, dy: 0.5), slowly: true)
        sleep(1)
        XCTAssertFalse(isHome, "let go early, it stays")
        drag(from: CGVector(dx: 0.2, dy: 0.5), to: CGVector(dx: 0.9, dy: 0.5))
        wait("a swipe goes back") { self.isHome }
        face("Nova").tap()
        wait("Nova opens") { !self.isHome }
        sleep(1)
        picture("3 Nova")
        // The name and the face open what belongs to the bot. A pull downward closes it.
        app.buttons["bot-page"].tap()
        XCTAssert(app.buttons["bot-page-close"].waitForExistence(timeout: 5))
        sleep(1)
        picture("3 Nova's page")
        app.buttons["bot-page-close"].tap()
        wait("the page is closed") { !self.app.buttons["bot-page-close"].exists }
        sleep(1)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 88, dy: app.buttons["bot-page"].frame.maxY - 8)).tap()
        XCTAssert(app.buttons["bot-page-close"].waitForExistence(timeout: 5), "the part of the face below the header counts too")
        drag(from: CGVector(dx: 0.3, dy: 0.45), to: CGVector(dx: 0.3, dy: 0.98))
        wait("the page is closed") { !self.app.buttons["bot-page-close"].exists }
        // Across the message box, to the next bot.
        let row = box.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        row.press(forDuration: 0.02, thenDragTo: box.coordinate(withNormalizedOffset: CGVector(dx: -0.3, dy: 0.5)), withVelocity: 900, thenHoldForDuration: 0)
        wait("Scout is next") { self.box.label == "Message Scout" }
        sleep(1)
        picture("4 Scout")
        app.buttons["message-face"].tap()
        sleep(1)
        picture("5 All bots over the message box")
        face("Mira").tap()
        wait("Mira opens") { self.box.label == "Message Mira" }
    }

    func testSending() {
        XCTAssert(face("Nova").waitForExistence(timeout: 20))
        face("Nova").tap()
        wait("Nova opens") { !self.isHome }
        box.tap()
        sleep(1)
        let empty = app.buttons["microphone"].frame.maxY - box.frame.minY
        app.typeText("What does tomorrow look like?")
        sleep(1)
        XCTAssertGreaterThan(app.buttons["microphone"].frame.maxY - box.frame.minY, empty + 10, "the box grows with its words")
        picture("6 Writing")
        app.buttons["Send"].tap()
        sleep(1)
        picture("7 Thinking")
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Nova: Your morning is free'")).firstMatch.waitForExistence(timeout: 10))
        sleep(3)
        picture("8 Answered")
        app.swipeDown(velocity: .fast)
        sleep(1)
        picture("9 Reading back")
        for _ in 0..<2 { app.swipeDown(velocity: .fast) }
        wait("far from the end, both ends are offered") { self.app.buttons["to-top"].isHittable && self.app.buttons["to-end"].isHittable }
        app.buttons["to-top"].tap()
        wait("at the top there is only the way down") { !self.app.buttons["to-top"].isHittable && self.app.buttons["to-end"].isHittable }
        sleep(1)
        picture("9 At the top")
        app.buttons["to-end"].tap()
        wait("at the end there is neither") { !self.app.buttons["to-top"].isHittable && !self.app.buttons["to-end"].isHittable }
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Nova: Your morning is free'")).firstMatch.isHittable)
        // The second thing Scout is asked, it looks up.
        app.buttons["message-face"].tap()
        face("Scout").tap()
        wait("Scout opens") { self.box.label == "Message Scout" }
        for text in ["Is it loud?", "Are you sure?"] {
            box.tap()
            app.typeText(text)
            app.buttons["Send"].tap()
            sleep(text == "Is it loud?" ? 4 : 6)
        }
        picture("9a Looking it up")
        sleep(5)
        picture("9b Looked up")
    }

    func testHoldingToTalk() {
        XCTAssert(face("Scout").waitForExistence(timeout: 20))
        let scout = face("Scout").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Up, away from the bar: it goes on without the finger.
        scout.press(forDuration: 1.5, thenDragTo: scout.withOffset(CGVector(dx: 0, dy: -140)))
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 5))
        XCTAssert(isHome, "nothing was sent")
        sleep(2)
        picture("10 Saying it")
        // Another app comes up. What was said waits.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssert(app.staticTexts["Interrupted. Nothing was sent."].waitForExistence(timeout: 5))
        picture("11 Interrupted")
        app.buttons["Cancel"].tap()
        wait("it is gone") { !self.app.buttons["Edit"].exists }
        // Let go to send.
        scout.press(forDuration: 2.5)
        wait("the message is in Scout's chat") { !self.isHome && self.box.label == "Message Scout" }
        sleep(1)
        picture("12 Sent by letting go")
        // The microphone's own release isn't a tap on it.
        app.buttons["microphone"].press(forDuration: 2)
        sleep(1)
        XCTAssertFalse(app.buttons["Cancel"].exists, "no second recording began")
    }

    func testSettingsFold() {
        XCTAssert(app.buttons["settings"].waitForExistence(timeout: 20))
        app.buttons["settings"].tap()
        XCTAssert(app.buttons["settings-back"].waitForExistence(timeout: 5))
        sleep(1)
        picture("13 Settings")
        drag(from: CGVector(dx: 0.5, dy: 0.7), to: CGVector(dx: 0.5, dy: 0.62), slowly: true)
        sleep(1)
        drag(from: CGVector(dx: 0.5, dy: 0.8), to: CGVector(dx: 0.5, dy: 0.55))
        sleep(1)
        picture("14 Settings, folded")
        drag(from: CGVector(dx: 0.1, dy: 0.6), to: CGVector(dx: 0.9, dy: 0.6))
        wait("a swipe goes back") { self.isHome }
    }

    /// iOS writes every text that can be translated twice. So this is longer than any language, and one that isn't doubled was forgotten.
    func testLongTexts() {
        restart(["-NSDoubleLocalizedStrings", "YES"])
        XCTAssert(face("Nova").waitForExistence(timeout: 20))
        picture("17 Home, long")
        face("Scout").tap()
        wait("Scout opens") { !self.isHome }
        sleep(1)
        picture("18 Scout, long")
        fits(["message-face", "microphone"])
        app.buttons["bot-page"].tap()
        XCTAssert(app.buttons["bot-page-close"].waitForExistence(timeout: 5))
        sleep(1)
        picture("19 Scout's page, long")
        fits(["bot-page-close"])
        app.buttons["bot-page-close"].tap()
        sleep(1)
        let microphone = app.buttons["microphone"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        microphone.press(forDuration: 1.5, thenDragTo: microphone.withOffset(CGVector(dx: 0, dy: -140)))
        let send = app.buttons["Send Send"]
        XCTAssert(send.waitForExistence(timeout: 5))
        sleep(1)
        picture("20 Saying it, long")
        for button in [send, app.buttons["Edit Edit"], app.buttons["Cancel Cancel"]] { XCTAssert(app.frame.contains(button.frame), button.label) }
        app.buttons["Cancel Cancel"].tap()
        sleep(1)
        drag(from: CGVector(dx: 0.2, dy: 0.5), to: CGVector(dx: 0.9, dy: 0.5))
        wait("a swipe goes back") { self.isHome }
        app.buttons["settings"].tap()
        XCTAssert(app.buttons["settings-back"].waitForExistence(timeout: 5))
        sleep(1)
        picture("21 Settings, long")
        let written = app.staticTexts.allElementsBoundByIndex.filter { $0.isHittable }.map(\.label) + app.buttons.allElementsBoundByIndex.filter { $0.isHittable }.map(\.label)
        XCTAssert(written.contains("Preferences Preferences"), written.description)
        XCTAssert(written.contains { $0.hasPrefix("About you About you") }, written.description)
    }

    func testReadFromTheRight() {
        restart(["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"])
        XCTAssert(face("Nova").waitForExistence(timeout: 20))
        picture("22 Home, from the right")
        XCTAssertLessThan(app.buttons["settings"].frame.midX, app.frame.midX)
        XCTAssertGreaterThan(face("Nova").frame.midX, face("Mira").frame.midX)
        face("Atlas").tap()
        wait("Atlas opens") { !self.isHome }
        sleep(1)
        picture("23 Atlas, from the right")
        XCTAssertLessThan(app.buttons["microphone"].frame.midX, app.buttons["message-face"].frame.midX)
        drag(from: CGVector(dx: 0.8, dy: 0.5), to: CGVector(dx: 0.1, dy: 0.5))
        wait("a swipe the other way goes back") { self.isHome }
        face("Nova").tap()
        wait("Nova opens") { !self.isHome }
        box.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(forDuration: 0.02, thenDragTo: box.coordinate(withNormalizedOffset: CGVector(dx: 1.3, dy: 0.5)), withVelocity: 900, thenHoldForDuration: 0)
        wait("Scout is next") { self.box.label == "Message Scout" }
        box.tap()
        app.typeText("Is it loud?")
        picture("24 Writing, from the right")
        app.buttons["Send"].tap()
        sleep(1)
        picture("25 Thinking, from the right")
        sleep(4)
        picture("26 Answered, from the right")
        app.buttons["message-face"].tap()
        sleep(1)
        picture("27 All bots, from the right")
        app.buttons["message-face"].tap()
        sleep(1)
        drag(from: CGVector(dx: 0.8, dy: 0.4), to: CGVector(dx: 0.1, dy: 0.4))
        wait("a swipe goes back again") { self.isHome }
        let scout = face("Scout").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        scout.press(forDuration: 1.5, thenDragTo: scout.withOffset(CGVector(dx: 0, dy: -140)))
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 5))
        sleep(1)
        picture("28 Saying it, from the right")
        XCTAssertLessThan(app.buttons["Send"].frame.midX, app.buttons["Cancel"].frame.midX)
        app.buttons["Cancel"].tap()
        sleep(1)
        app.buttons["settings"].tap()
        XCTAssert(app.buttons["settings-back"].waitForExistence(timeout: 5))
        sleep(1)
        picture("29 Settings, from the right")
        XCTAssertGreaterThan(app.buttons["settings-back"].frame.midX, app.frame.midX)
        drag(from: CGVector(dx: 0.5, dy: 0.8), to: CGVector(dx: 0.5, dy: 0.55))
        sleep(1)
        picture("30 Settings, folded, from the right")
    }

    private func restart(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = ["-example"] + arguments
        app.launch()
    }

    private func fits(_ names: [String]) {
        for name in names { XCTAssert(app.frame.contains(app.buttons[name].frame), name) }
    }

    func testLightAndLarge() {
        app.terminate()
        app.launchArguments = ["-example", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        XCUIDevice.shared.appearance = .light
        app.launch()
        XCTAssert(face("Scout").waitForExistence(timeout: 20))
        picture("15 Light and large")
        face("Scout").tap()
        wait("Scout opens") { !self.isHome }
        sleep(1)
        picture("16 Scout, light and large")
        XCUIDevice.shared.appearance = .dark
    }
}
