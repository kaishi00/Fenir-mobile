import ImageIO
import SwiftUI

/// A picture that moves, again and again, as long as it is on screen. Before its first one is ready it stands still.
struct MovingPicture: View {
    let data: Data
    let still: UIImage
    @State private var plays = Plays()

    var body: some View {
        Image(uiImage: plays.now ?? still).resizable()
            .onAppear { plays.begin(data) }
            .onDisappear { plays.end() }
    }
}

@MainActor @Observable private final class Plays {
    private(set) var now: UIImage?
    /// Rises with each beginning and end, so that one that was ended stops itself.
    @ObservationIgnored private var turn = 0

    func begin(_ data: Data) {
        turn += 1
        let mine = turn
        // iOS tells of each picture when its time has come, always on the main thread.
        CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, image, stop in
            guard let self, self.turn == mine else { return stop.pointee = true }
            self.now = UIImage(cgImage: image)
        }
    }
    func end() { turn += 1 }
}
