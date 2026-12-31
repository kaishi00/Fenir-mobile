import XCTest

/// A finger on the real app. Each step leaves a picture in the results, to look at.
@MainActor final class FeelTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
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

    func testLightAndLarge() {
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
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
