import Network
import XCTest

/// Getting in, by finger. A stand-in says what Fenir would, and lets nobody in.
@MainActor final class GateTests: XCTestCase {
    private var app: XCUIApplication!
    private var standIn: StandIn!

    override func setUp() async throws {
        continueAfterFailure = false
        standIn = try await StandIn()
    }

    override func tearDown() async throws { standIn.stop() }

    private func start(_ arguments: [String] = []) {
        app = XCUIApplication()
        // No address from an earlier run.
        app.launchArguments = ["-where", ""] + arguments
        app.launch()
        XCTAssert(app.textFields["gate-place"].waitForExistence(timeout: 40))
    }

    private func picture(_ name: String) {
        sleep(1)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func type(_ text: String, in field: XCUIElement) {
        XCTAssert(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(text)
    }

    private func problem(_ part: String) {
        let problem = app.staticTexts["gate-problem"]
        XCTAssert(problem.waitForExistence(timeout: 40))
        XCTAssert(problem.label.contains(part), problem.label)
        sleep(1)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists { XCTAssertLessThanOrEqual(problem.frame.maxY, keyboard.frame.minY, "it can be read while the keyboard is up") }
    }

    func testSigningIn() {
        start()
        picture("31 Where it is")
        // Nothing listens there.
        type("127.0.0.1:9", in: app.textFields["gate-place"])
        app.buttons["gate-go"].tap()
        problem("No Fenir answers there")
        picture("31b Nobody there, with the keyboard")
        app.terminate()
        start()
        type("http://example.com", in: app.textFields["gate-place"])
        app.buttons["gate-go"].tap()
        problem("isn’t encrypted")
        picture("32 Not encrypted")
        app.terminate()
        start()
        type("127.0.0.1:\(standIn.port)\n", in: app.textFields["gate-place"])
        type("Ana", in: app.textFields["gate-name"])
        type("not the right one", in: app.secureTextFields["gate-password"])
        app.buttons["gate-go"].tap()
        problem("The stand-in lets nobody in.")
        picture("33 Sign in")
        app.buttons["gate-back"].tap()
        XCTAssert(app.textFields["gate-place"].waitForExistence(timeout: 10))
    }

    func testAnInvitation() {
        start()
        type("http://127.0.0.1:\(standIn.port)/join#ABCD-EFGH\n", in: app.textFields["gate-place"])
        XCTAssert(app.secureTextFields["gate-newPassword"].waitForExistence(timeout: 40))
        picture("34 Invited")
        type("short\n", in: app.secureTextFields["gate-newPassword"])
        problem("a little longer")
    }

    func testLookingAround() {
        start()
        app.buttons["I don’t have one yet"].tap()
        XCTAssert(app.buttons["gate-back"].waitForExistence(timeout: 10))
        picture("35 None yet")
        app.buttons["gate-go"].tap()
        XCTAssert(app.buttons["face-Nova"].waitForExistence(timeout: 20))
    }

    func testLongAndFromTheRight() {
        start(["-NSDoubleLocalizedStrings", "YES", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        picture("36 Where it is, long and large")
        app.terminate()
        start(["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"])
        type("127.0.0.1:\(standIn.port)\n", in: app.textFields["gate-place"])
        XCTAssert(app.textFields["gate-name"].waitForExistence(timeout: 40))
        picture("37 Sign in, from the right")
        XCTAssertGreaterThan(app.buttons["gate-back"].frame.midX, app.frame.midX)
    }
}

/// Answers the few things that are asked before anyone is signed in.
private final class StandIn: Sendable {
    private let listener: NWListener
    let port: UInt16

    init() async throws {
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: how)
        self.listener = listener
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            StandIn.hear(connection, Data())
        }
        let (states, told) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { told.yield($0) }
        listener.start(queue: .global())
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
        port = listener.port?.rawValue ?? 0
    }

    func stop() { listener.cancel() }

    /// Waits for the whole question, so that the app never finds the connection closed while it still sends.
    private static func hear(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            guard let data, error == nil else { return connection.cancel() }
            let heard = before + data
            let text = String(decoding: heard, as: UTF8.self)
            guard let end = text.range(of: "\r\n\r\n") else { return isComplete ? connection.cancel() : hear(connection, heard) }
            let length = text[..<end.lowerBound].split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
            guard text[end.upperBound...].utf8.count >= length else { return hear(connection, heard) }
            let (status, body) = text.hasPrefix("GET /v1/house ") ? ("200 OK", #"{"setUp":true}"#)
                : text.hasPrefix("POST /v1/join/look ") ? ("200 OK", #"{"kind":"invite","name":"Ben","by":"Ana"}"#)
                : ("403 Forbidden", #"{"error":"The stand-in lets nobody in."}"#)
            let answer = "HTTP/1.1 \(status)\r\ncontent-type: application/json\r\ncontent-length: \(body.utf8.count)\r\nconnection: close\r\n\r\n\(body)"
            connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
