import SwiftUI
import UIKit

/// Holding a face or the microphone to talk.
///
/// SwiftUI's own gestures don't tell a finger that was lifted from one that was taken away. UIKit does:
/// only `.ended` is the person letting go, and `.cancelled` and `.failed` never send anything.
struct Hold: UIGestureRecognizerRepresentable {
    let began: () -> Void
    let slidUp: () -> Void
    let lifted: () -> Void
    let interrupted: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGFloat = 0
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
        let y = press.location(in: nil).y
        switch press.state {
        case .began:
            context.coordinator.start = y
            began()
        case .changed:
            if context.coordinator.start - y > 70 { slidUp() }
        case .ended:
            lifted()
        case .cancelled, .failed:
            interrupted()
        default: break
        }
    }
}

extension Hold {
    @MainActor init(talkTo id: String, in model: AppModel) {
        self.init {
            Motion.with(Motion.panel) { model.talk(to: id, held: true) }
        } slidUp: {
            Motion.with(Motion.quick) { model.slidUp() }
        } lifted: {
            Motion.with(.easeOut(duration: 0.17)) { model.lifted() }
        } interrupted: {
            Motion.with(Motion.quick) { model.interrupted() }
        }
    }
}
