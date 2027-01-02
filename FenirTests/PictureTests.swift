import ImageIO
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Fenir

/// Pictures that people send, and how they stand in a chat.
@MainActor struct PictureTests {
    private func photo(wide: Int, high: Int, type: UTType = .jpeg) throws -> URL {
        let how = UIGraphicsImageRendererFormat()
        how.scale = 1
        how.opaque = type == .jpeg
        let image = UIGraphicsImageRenderer(size: CGSize(width: wide, height: high), format: how).image { paper in
            UIColor.systemTeal.setFill()
            paper.fill(CGRect(x: 0, y: 0, width: wide / 2, height: high))
        }
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let to = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(to, try #require(image.cgImage), [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 52.5, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(to))
        return file
    }

    @Test(arguments: [UTType.jpeg, .png, .heic]) func theSmallCopySaysNothingOfWhere(type: UTType) throws {
        let copy = try #require(SmallCopy.of(try photo(wide: 3000, high: 2000, type: type)))
        #expect(copy.wide == 1600 && (1066...1067).contains(copy.high) /* HEIC rounds down */ && copy.data.count <= SmallCopy.largest)
        let source = try #require(CGImageSourceCreateWithData(copy.data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(about?[kCGImagePropertyPixelWidth] as? Int == 1600 && about?[kCGImagePropertyGPSDictionary] == nil)
    }

    /// As the web app makes them: a WebP, or a PNG where a browser writes no WebP.
    @Test(.shows("bot.picture"), arguments: [true, false]) func aBotShowsThePictureThatItWasGiven(webP: Bool) async throws {
        let webp = "UklGRuwAAABXRUJQVlA4IOAAAADQEwCdASoAAQABP3G42WW0ryunICgCkC4JaQDYRvTS+QBPYB77ZOQ96URDIiIiIZFFIRERERDIiJ6IiIiIZERETSV9EREQyIiJxLXCIiIiGRFAl6iGREREQyk1QREQyIiIiWyroiIhkRERNJX0RERDIiInEtcItsIiIiJbKuiIiGRERE0lfREREMusQpVUEREMiLKiKIUDEUDEQu8QpVUEREMiLKiIgAD+0Mr/kd5++mOP/SePdCIABzQiEGuFo5WjHDahYnLZo2T9pqeQIDcDqB1VfoK+EAEL9oaloQAAAA=="
        let fenir = PretendFenir(), id = UUID().uuidString, png = try Data(contentsOf: photo(wide: 256, high: 256, type: .png))
        let given = webP ? Data(base64Encoded: webp) : png
        fenir.look = ["face": ["shape": "wolf"], "picture": ["id": id, "moves": true, "color": "#3366cc"] as [String: Any]]
        fenir.pictures = ["/v1/bots/b/picture/\(id)": try #require(given), "/v1/bots/b/picture/\(id)?moving=true": Data("moves".utf8)]
        let live = Live(me: Wire.Me(person: "ana", name: "Ana", role: "owner", session: "s"), asker: Asker(way: fenir, secret: "s"), saves: Saves(person: "ana", in: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)))
        let feed = Feed(live: live, address: try #require(URL(string: "http://fenir.local")))
        live.begin()
        defer { live.end(forget: true) }
        await until("its own picture is there, not the drawing") { if case .picture = feed.household.conversations.first?.bot.face { true } else { false } }
        await until("and how it moves") { feed.household.conversations.first?.bot.moving?.data == Data("moves".utf8) }
    }

    /// What the phone makes, as the phone plays it: red, and then blue.
    @Test(.shows("bot.picture")) func itReallyMoves() async throws {
        func all(_ color: [UInt8]) -> WebP.Frame { WebP.Frame(picture: WebP.Square(side: 64, rgba: Array(repeating: color, count: 64 * 64).flatMap(\.self)), ms: 300) }
        let own = try #require(OwnPicture([all([255, 0, 0, 255]), all([0, 0, 255, 255])], id: "a")), host = UIHostingController(rootView: MovingPicture(data: try #require(own.moving), still: try #require(UIImage(data: own.still))).frame(width: 64, height: 64))
        host.safeAreaRegions = []
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.isHidden = false
        var seen: Set<String> = []
        await until("both were there") {
            let shot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            if let color = shot.strongestColor { seen.insert(color.red > color.blue ? "red" : "blue") }
            return seen.count == 2
        }
        #expect(seen.count == 2)
    }

    @Test func whatIsNoPictureHasNoCopy() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("%PDF-1.7 and more".utf8).write(to: file)
        #expect(SmallCopy.of(file) == nil)
    }

    /// Its place is the same before and after a picture is there. Leaves a picture to look at.
    @Test func filesInAChat() async throws {
        let copy = try #require(SmallCopy.of(try photo(wide: 1200, high: 900))), bot = MadeUp.household(now: .now, quick: true).conversations[0].bot
        func picture(_ name: String) -> Attached { Attached(id: "\(name)-\(UUID().uuidString)", name: "\(name).jpg", size: 1, wide: 1200, high: 900) }
        let pdf = Attached(id: "p", name: "Lease for the apartment in Rue de la Station, signed.pdf", size: 1_240_000)
        let kinds: [TranscriptRow.Kind] = [
            .files([picture("one")], isMine: true, below: nil), .files((0..<5).map { picture("\($0)") } + [pdf], isMine: true, below: "Waits for the connection"),
            .files([pdf, Attached(id: "g", name: "Old.txt", state: .gone), Attached(id: "f", name: "Film.iso", state: .failed("Fenir can’t read this kind of file."))], isMine: false, below: nil),
        ]
        let all = VStack(spacing: 20) { ForEach(0..<kinds.count, id: \.self) { RowCard(kind: kinds[$0], bot: bot, acts: FileActs(picture: { _ in copy.data })) } }.frame(width: 361).padding(16).background(Color.page)
        let host = UIHostingController(rootView: all)
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first // or nothing is drawn
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(900))
        #expect(host.sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)) == size)
        let shot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        Attachment.record(try #require(shot.pngData()), named: "files in a chat.png")
    }
}
