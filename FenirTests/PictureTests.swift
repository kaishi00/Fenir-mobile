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
