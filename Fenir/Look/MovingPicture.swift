import ImageIO
import SwiftUI

/// A picture that moves, again and again, as long as it can be seen. Before its first one is ready it stands still.
/// It shows its parts itself: what iOS has for that is meant for GIF and PNG, and ends when the file says so.
struct MovingPicture: View {
    let data: Data
    let still: UIImage
    @State private var now: UIImage?
    @State private var place = Place()

    var body: some View {
        Image(uiImage: now ?? still).resizable()
            .background { Probe(place: place).accessibilityHidden(true) }
            .task { await play() }
    }

    private func play() async {
        guard let parts = Parts(data), parts.count > 1 else { return }
        let clock = ContinuousClock()
        var n = 0, next = clock.now
        while !Task.isCancelled {
            // Pages that lie behind the one on screen are only hidden, and still there.
            guard place.isSeen else {
                try? await Task.sleep(for: .milliseconds(300))
                next = clock.now
                continue
            }
            let (image, ms) = await parts.part(n)
            if Task.isCancelled { return }
            if let image { now = image }
            n = (n + 1) % parts.count
            // After a break it goes on from there, and doesn't hurry after what it missed.
            next = max(next + .milliseconds(ms), clock.now)
            try? await Task.sleep(until: next, clock: clock)
        }
    }

    /// Only one asks for them at a time.
    private final class Parts: @unchecked Sendable {
        private let source: CGImageSource
        let count: Int

        init?(_ data: Data) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            (self.source, count) = (source, CGImageSourceGetCount(source))
        }
        /// Decoded away from the screen.
        nonisolated func part(_ n: Int) async -> (image: UIImage?, ms: Double) {
            let how: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
            let image = CGImageSourceCreateImageAtIndex(source, n, how as CFDictionary)
            return (image.map { UIImage(cgImage: $0) }, PickedPicture.time(of: n, in: source) ?? 100)
        }
    }

    @MainActor private final class Place {
        weak var view: UIView?
        var isSeen: Bool {
            guard let window = view?.window, window.windowScene?.activationState != .background else { return false }
            var at = view
            while let one = at {
                if one.isHidden { return false }
                at = one.superview
            }
            return true
        }
    }
    private struct Probe: UIViewRepresentable {
        let place: Place
        func makeUIView(context _: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            place.view = view
            return view
        }
        func updateUIView(_ view: UIView, context _: Context) { place.view = view }
    }
}
