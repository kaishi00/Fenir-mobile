import Foundation
import Testing
@testable import Fenir

struct AwayTests {
    private let key = String(repeating: "a", count: 64)

    @Test func aScannedCodeSaysWhereAndWhatFor() throws {
        let link = try #require(AppLink("fenir://open#k=\(key)&r=https%3A%2F%2Frelay.example.org%2F&a=192.168.1.5%3A45871&a=%5Bfd00%3A%3A1%5D%3A45871&c=Zm9v_-9&new=1"))
        #expect(link.key == key)
        #expect(link.relay == "https://relay.example.org/")
        #expect(link.at == ["192.168.1.5:45871", "[fd00::1]:45871"])
        #expect(link.code == "Zm9v_-9")
    }

    @Test(arguments: ["", "https://example.org/#k=1", "fenir://open#c=abc", "fenir://open#k=short", "fenir://open#u=javascript%3Aalert(1)"])
    func whatIsntOneIsRefused(_ typed: String) { #expect(AppLink(typed) == nil) }

    @Test func anAnswerIsReadWhole() {
        let whole = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi", pieces = "HTTP/1.1 403 Forbidden\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n"
        #expect(Http.answer(Data(whole.utf8)) == Http.Answer(status: 200, body: Data("hi".utf8)))
        #expect(Http.answer(Data(pieces.utf8)) == Http.Answer(status: 403, body: Data("abcde".utf8)))
        #expect(Http.answer(Data(whole.dropLast().utf8)) == nil)
        #expect(Http.answer(Data(pieces.dropLast(6).utf8)) == nil)
    }

    @Test(arguments: ["Transfer-Encoding: chunked\r\n\r\n7fffffffffffffff\r\nabc\r\n", "Transfer-Encoding: chunked\r\n\r\n-1\r\nabc\r\n", "Content-Length: -1\r\n\r\nhi", "Content-Length: 9223372036854775807\r\n\r\nhi"])
    func aSizeThatCantBeIsRefused(_ rest: String) { #expect(Http.answer(Data("HTTP/1.1 200 OK\r\n\(rest)".utf8)) == nil) }

    @Test func whatWasEndedNeverConnectsAgain() async throws {
        let link = try #require(AppLink("fenir://open#k=\(key)&a=127.0.0.1%3A9")), far = Far(link: link, secret: Far.newSecret())
        await far.end()
        await #expect(throws: Far.Unreachable.self) { try await far.ask("GET", "/v1/me") }
    }
}
