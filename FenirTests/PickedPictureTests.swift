import AVFoundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Fenir

/// What a person picks for a bot, from the file to what goes to Fenir. Each is red on its left and blue on its right.
@MainActor struct PickedPictureTests {
    private func drawn(wide: Int = 400, high: Int = 200) throws -> CGImage {
        let paper = try #require(CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        paper.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        paper.fill(CGRect(x: 0, y: 0, width: wide / 2, height: high))
        paper.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        paper.fill(CGRect(x: wide / 2, y: 0, width: wide - wide / 2, height: high))
        return try #require(paper.makeImage())
    }
    private func place() -> URL { FileManager.default.temporaryDirectory.appending(path: "picked-\(UUID().uuidString)") }
    private func picture(_ type: UTType, count: Int = 1, about: [CFString: Any] = [:]) throws -> Picked {
        let file = place(), to = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, count, nil))
        for _ in 0..<count { CGImageDestinationAddImage(to, try drawn(), about as CFDictionary) }
        #expect(CGImageDestinationFinalize(to))
        return Picked(file: file, name: "a")
    }
    private func film(seconds: Int) async throws -> Picked {
        let file = place(), end = file.appendingPathExtension("mov"), writer = try AVAssetWriter(outputURL: end, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 400, AVVideoHeightKey: 200])
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 400, kCVPixelBufferHeightKey as String: 200])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let image = try drawn()
        for n in 0..<seconds * 10 {
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(into.pixelBufferPool), &made)
            let pixels = try #require(made)
            CVPixelBufferLockBaseAddress(pixels, [])
            CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: 400, height: 200))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            #expect(into.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try FileManager.default.moveItem(at: end, to: file) // as the app keeps it, with the end only in its name
        return Picked(file: file, name: "A film.mov")
    }
    /// Red, green and blue in the middle of it.
    private func middle(_ frame: WebP.Frame) -> [UInt8] { let at = (frame.picture.side * frame.picture.side / 2 + frame.picture.side / 2) * 4; return Array(frame.picture.rgba[at..<at + 3]) }

    @Test(.shows("bot.picture"), arguments: [UTType.jpeg, .png, .heic]) func aPhotoStandsStill(type: UTType) async throws {
        let source = try await PickedPicture.open(picture(type))
        guard case .still = source.kind else { Issue.record("it stands still"); return }
        #expect(source.size == CGSize(width: 400, height: 200))
        var part = PicturePart(wide: 400, high: 200)
        part.move(right: -1)
        let frames = try await source.frames(part, from: 0, long: 0) { _ in }
        #expect(frames.count == 1 && middle(frames[0])[0] > 200 && middle(frames[0])[2] < 60) // its left half, which is red
        let own = try await source.made(part, from: 0, long: 0, id: "a") { _ in }
        #expect(own.moving == nil && UIImage(data: own.still)?.size == CGSize(width: 256, height: 256))
    }

    /// A photo that was taken on its side is measured as people see it.
    @Test func aPhotoStandsUpright() async throws {
        let source = try await PickedPicture.open(picture(.jpeg, about: [kCGImagePropertyOrientation: 6]))
        #expect(source.size == CGSize(width: 200, height: 400) && source.first.size == source.size)
        var part = PicturePart(wide: 200, high: 400)
        part.move(down: -1)
        #expect(try await middle(source.frames(part, from: 0, long: 0) { _ in }[0])[0] > 200)
    }

    @Test(.shows("bot.picture"), arguments: [UTType.gif, .png]) func aMovingOneMoves(type: UTType) async throws {
        let time: [CFString: Any] = type == .gif ? [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]] : [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.2]]
        let source = try await PickedPicture.open(picture(type, count: 5, about: time))
        guard case .moving = source.kind else { Issue.record("it moves"); return }
        let part = PicturePart(wide: 400, high: 200), frames = try await source.frames(part, from: 0, long: 0) { _ in }
        #expect(frames.count == 5 && frames.allSatisfy { abs($0.ms - 200) < 1 })
        let moving = try await source.made(part, from: 0, long: 0, id: "a") { _ in }.moving
        #expect(CGImageSourceCreateWithData(try #require(moving) as CFData, nil).map { CGImageSourceGetCount($0) } ?? 0 >= 1)
    }

    @Test(.shows("bot.picture")) func aPartOfAFilmMoves() async throws {
        let source = try await PickedPicture.open(film(seconds: 3))
        defer { try? FileManager.default.removeItem(at: source.file) }
        guard case .film = source.kind else { Issue.record("it is a film"); return }
        #expect(source.size == CGSize(width: 400, height: 200) && abs(source.seconds - 3) < 0.2)
        var part = PicturePart(wide: 400, high: 200)
        part.move(right: 1)
        let frames = try await source.frames(part, from: 1, long: 2) { _ in }
        #expect(abs(frames.reduce(0) { $0 + $1.ms } - 2000) < 1)
        #expect(try #require(frames.first.map(middle))[2] > 180) // its right half, which is blue
    }

    @Test func whatIsNeitherIsSaid() async throws {
        let file = place()
        try Data("%PDF-1.7 and more".utf8).write(to: file)
        await #expect(throws: PickedPicture.CantOpen.self) { try await PickedPicture.open(Picked(file: file, name: "a.pdf")) }
    }
}
