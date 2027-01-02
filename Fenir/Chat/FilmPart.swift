import AVFoundation
import SwiftUI

/// A part of a film, again and again. Without its sound, so that music from another app goes on.
struct FilmPart: UIViewRepresentable {
    let source: PickedPicture
    let from: Double, long: Double
    let plays: Bool

    func makeUIView(context _: Context) -> FilmView { FilmView(source.file) }
    func updateUIView(_ view: FilmView, context _: Context) { view.show(from: from, long: long, plays: plays) }
    static func dismantleUIView(_ view: FilmView, coordinator _: ()) { view.end() }
}

final class FilmView: UIView {
    private let player = AVPlayer()
    private var part = (from: 0.0, long: 0.0), plays = false
    private var opening: Task<Void, Never>?, ends: (any NSObjectProtocol)?

    override static var layerClass: AnyClass { AVPlayerLayer.self }

    init(_ file: URL) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        let layer = layer as? AVPlayerLayer
        layer?.player = player
        layer?.videoGravity = .resize // its place has its shape
        player.preventsDisplaySleepDuringVideoPlayback = false
        opening = Task { [weak self] in
            let film = AVURLAsset(url: file), silent = AVMutableComposition()
            guard let track = try? await film.loadTracks(withMediaType: .video).first, let (range, turned) = try? await track.load(.timeRange, .preferredTransform),
                  let own = silent.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid), (try? own.insertTimeRange(range, of: track, at: .zero)) != nil, !Task.isCancelled else { return }
            own.preferredTransform = turned
            self?.play(AVPlayerItem(asset: silent))
        }
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    func show(from: Double, long: Double, plays: Bool) {
        let isNew = part != (from, long)
        (part, self.plays) = ((from, long), plays)
        if isNew { begin() } else if plays { player.play() } else { player.pause() }
    }
    func end() {
        opening?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let ends { NotificationCenter.default.removeObserver(ends) }
    }

    private func play(_ item: AVPlayerItem) {
        player.replaceCurrentItem(with: item)
        ends = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.begin() }
        }
        begin()
    }
    private func begin() {
        guard let item = player.currentItem else { return }
        item.forwardPlaybackEndTime = CMTime(seconds: part.from + part.long, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: part.from, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if plays { player.play() }
    }
}
