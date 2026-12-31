import AVFAudio
import CallKit
import UIKit

/// Everything that takes the microphone or the screen away from the person: a phone call, the lock button,
/// another app, the system's own gestures.
@MainActor final class Interruptions: NSObject, CXCallObserverDelegate {
    private let happened: () -> Void
    private let calls = CXCallObserver()

    init(happened: @escaping () -> Void) {
        self.happened = happened
        super.init()
        calls.setDelegate(self, queue: .main)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interrupted), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
    }

    @objc private func interrupted() { happened() }

    /// A call that shows as a banner leaves the app active, so it has to be asked for.
    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        guard !call.hasEnded else { return }
        MainActor.assumeIsolated { happened() }
    }
}
