import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// A photo, a picture that moves or a film that someone picked for a bot. Its bytes say what it is, not its name.
struct PickedPicture: Sendable {
    enum Kind: Sendable {
        case still
        /// All of it, to show while one chooses.
        case moving(Data)
        case film
    }
    let kind: Kind
    /// Fenir's own copy. Whoever asked for it removes it.
    let file: URL
    /// How it begins, upright and no larger than a screen needs.
    let first: UIImage
    /// As wide and high as it is when it stands upright.
    let size: CGSize
    /// Of a film: how long its pictures go on, and when they begin. Its sound can be longer.
    var seconds = 0.0, begins = 0.0

    /// For the person.
    struct CantOpen: Error {}

    static func open(_ picked: Picked) async throws -> PickedPicture {
        if let source = CGImageSourceCreateWithURL(picked.file as CFURL, nil), let type = CGImageSourceGetType(source) as String?, UTType(type)?.conforms(to: .image) == true {
            // Some photos hold more than one picture, and don't move. One that moves is taken as it lies, since each part of it is.
            let moves = CGImageSourceGetCount(source) > 1 && time(of: 0, in: source) != nil
            guard let first = small(source, longest: 1600, upright: !moves), let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let one = about[kCGImagePropertyPixelWidth] as? Double, let other = about[kCGImagePropertyPixelHeight] as? Double else { throw CantOpen() }
            let onItsSide = !moves && (5...8).contains(about[kCGImagePropertyOrientation] as? Int ?? 1)
            let size = onItsSide ? CGSize(width: other, height: one) : CGSize(width: one, height: other)
            return try PickedPicture(kind: moves ? .moving(Data(contentsOf: picked.file, options: .mappedIfSafe)) : .still, file: picked.file, first: UIImage(cgImage: first), size: size)
        }
        // A film is only opened by its name's end.
        let end = (picked.name as NSString).pathExtension, file = picked.file.appendingPathExtension(end.isEmpty ? "mov" : end)
        do {
            try FileManager.default.moveItem(at: picked.file, to: file)
            let film = AVURLAsset(url: file)
            guard let track = try await film.loadTracks(withMediaType: .video).first else { throw CantOpen() }
            let (natural, turned, range) = try await track.load(.naturalSize, .preferredTransform, .timeRange), seconds = range.duration.seconds, begins = range.start.seconds
            let size = CGRect(origin: .zero, size: natural).applying(turned).size
            guard size.width > 0, size.height > 0, seconds.isFinite, seconds > 0, begins.isFinite else { throw CantOpen() }
            let first = try await pictures(of: film, largest: CGSize(width: 1600, height: 1600)).image(at: range.start).image
            return PickedPicture(kind: .film, file: file, first: UIImage(cgImage: first), size: size, seconds: seconds, begins: begins)
        } catch {
            try? FileManager.default.removeItem(at: file)
            if Task.isCancelled { throw CancellationError() }
            throw CantOpen()
        }
    }

    /// This part of it as Fenir keeps it. `from` and `long`, in seconds, are of a film. `far`: hears how far it is, from 0 to 1.
    func made(_ part: PicturePart, from: Double, long: Double, id: String, far: @Sendable (Double) -> Void) async throws -> OwnPicture {
        let frames = try await frames(part, from: from, long: long) { far(0.6 * $0) }
        let own = OwnPicture(frames, id: id) { far(0.6 + 0.4 * $0) }
        try Task.checkCancellation()
        guard let own else { throw CantOpen() }
        return own
    }

    func frames(_ part: PicturePart, from: Double, long: Double, far: @Sendable (Double) -> Void) async throws -> [WebP.Frame] {
        // Only as large as it has to be for the part to be sharp.
        let sharp = Double(OwnPicture.side) / part.side
        switch kind {
        case .still:
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let all = Self.small(source, longest: Int((max(part.wide, part.high) * min(1, sharp)).rounded(.up))), let square = Self.square(all, part) else { throw CantOpen() }
            return [WebP.Frame(picture: square, ms: 0)]
        case .moving(let data):
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw CantOpen() }
            let count = CGImageSourceGetCount(source), longest = min(3072 /* 36 MB for a square one, which is still sharp as close as one can go */, max(1024, Int((max(part.wide, part.high) * min(1, sharp)).rounded(.up))))
            var frames: [WebP.Frame] = [], least = 1000 / OwnPicture.often - 1
            for n in 0..<count {
                try Task.checkCancellation()
                let ms = Self.time(of: n, in: source) ?? 100
                // Those that come faster than it will show them aren't even drawn.
                if let last = frames.last, last.ms < least {
                    frames[frames.count - 1].ms += ms
                } else {
                    try autoreleasepool {
                        guard let one = Self.part(n, of: source, longest: longest), let square = Self.square(one, part) else { throw CantOpen() }
                        frames.append(WebP.Frame(picture: square, ms: ms))
                    }
                    // Once there are too many, every second one goes, and its time to the one before.
                    if frames.count > OwnPicture.mostAtOnce {
                        least = least * 2 + 1
                        frames = stride(from: 0, to: frames.count, by: 2).map { WebP.Frame(picture: frames[$0].picture, ms: frames[$0].ms + ($0 + 1 < frames.count ? frames[$0 + 1].ms : 0)) }
                    }
                }
                far(Double(n + 1) / Double(count))
            }
            return frames
        case .film:
            let count = max(2, min(OwnPicture.mostAtOnce, Int(long * OwnPicture.often))), each = long / Double(count)
            let scale = min(1, sharp), take = Self.pictures(of: AVURLAsset(url: file), largest: CGSize(width: (part.wide * scale).rounded(.up), height: (part.high * scale).rounded(.up)))
            let near = CMTime(seconds: each / 2, preferredTimescale: 6000)
            (take.requestedTimeToleranceBefore, take.requestedTimeToleranceAfter) = (near, near)
            var frames: [WebP.Frame] = [], done = 0
            for await one in take.images(for: (0..<count).map { CMTime(seconds: begins + from + (Double($0) + 0.5) * each, preferredTimescale: 6000) }) {
                try Task.checkCancellation()
                if let image = try? one.image, let square = Self.square(image, part) {
                    frames.append(WebP.Frame(picture: square, ms: each * 1000))
                } else if !frames.isEmpty {
                    frames[frames.count - 1].ms += each * 1000 // the one before stays longer
                }
                done += 1
                far(Double(done) / Double(count))
            }
            try Task.checkCancellation()
            if frames.isEmpty { throw CantOpen() }
            return frames
        }
    }

    private static func pictures(of film: AVAsset, largest: CGSize) -> AVAssetImageGenerator {
        let take = AVAssetImageGenerator(asset: film)
        take.appliesPreferredTrackTransform = true
        take.maximumSize = largest
        return take
    }

    /// Never opens all of a large photo at once.
    private static func small(_ source: CGImageSource, longest: Int, upright: Bool = true) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: upright, kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary)
    }

    /// One part of a picture that moves, as it lies. A large one comes smaller, since a phone ends an app whose pictures take all its memory.
    static func part(_ n: Int, of source: CGImageSource, longest: Int) -> CGImage? {
        let about = CGImageSourceCopyPropertiesAtIndex(source, n, nil) as? [CFString: Any], wide = about?[kCGImagePropertyPixelWidth] as? Int ?? 0, high = about?[kCGImagePropertyPixelHeight] as? Int ?? 0
        if max(wide, high) <= longest { return CGImageSourceCreateImageAtIndex(source, n, [kCGImageSourceShouldCache: false] as CFDictionary) }
        return CGImageSourceCreateThumbnailAtIndex(source, n, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longest, kCGImageSourceShouldCache: false] as CFDictionary)
    }

    /// How long one of them shows, in milliseconds. Nil if it says nothing of that.
    static func time(of n: Int, in source: CGImageSource) -> Double? {
        guard let about = CGImageSourceCopyPropertiesAtIndex(source, n, nil) as? [CFString: Any] else { return nil }
        let kinds = [(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime), (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
                     (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime), (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime)]
        for (kind, exact, usual) in kinds {
            guard let its = about[kind] as? [CFString: Any], let seconds = (its[exact] ?? its[usual]) as? Double else { continue }
            return seconds > 0.01 ? seconds * 1000 : 100 // as browsers show what says no time
        }
        return nil
    }

    /// Drawn anew, so that nothing says when or where it was taken.
    private static func square(_ image: CGImage, _ part: PicturePart) -> WebP.Square? {
        let side = OwnPicture.side
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let paper = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            paper.interpolationQuality = .high
            // It is measured from the top, and paper from the bottom.
            let by = Double(side) / part.side
            paper.draw(image, in: CGRect(x: -part.left * by, y: (part.top + part.side - part.high) * by, width: part.wide * by, height: part.high * by))
            return true
        }
        guard drawn else { return nil }
        // Paper keeps a color as strong as one sees it, and a WebP keeps the color itself.
        for at in stride(from: 0, to: rgba.count, by: 4) where rgba[at + 3] < 255 {
            let seen = Int(rgba[at + 3])
            for c in at..<at + 3 { rgba[c] = seen == 0 ? 0 : UInt8(min(255, (Int(rgba[c]) * 255 + seen / 2) / seen)) }
        }
        return WebP.Square(side: side, rgba: rgba)
    }
}
