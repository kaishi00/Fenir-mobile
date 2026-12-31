import SwiftUI
import UIKit

/// Holding a face or the microphone to talk.
///
/// SwiftUI's own gestures don't tell a finger that was lifted from one that was taken away. UIKit does:
/// only `.ended` is the person letting go, and `.cancelled` and `.failed` never send anything.
struct Hold: UIGestureRecognizerRepresentable {
    let talkTo: String
    let model: AppModel

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGFloat = 0
        /// This finger's name, while it is down.
        var hold: UUID?
        /// The button under the finger still shows that it is pressed.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !(other is UIPanGestureRecognizer) }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.26
        press.allowableMovement = 9
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let finger = context.coordinator, y = press.location(in: nil).y
        switch press.state {
        case .began:
            finger.start = y
            Motion.with(Motion.panel) { finger.hold = model.held(talkTo) }
        case .changed:
            if finger.start - y > 70, let hold = finger.hold { Motion.with(Motion.quick) { model.slidUp(hold) } }
        case .ended:
            guard let hold = finger.hold else { return }
            finger.hold = nil
            Motion.with(.easeOut(duration: 0.17)) { model.lifted(hold) }
        case .cancelled, .failed:
            guard let hold = finger.hold else { return }
            finger.hold = nil
            Motion.with(Motion.quick) { model.taken(hold) }
        default: break
        }
    }
}
