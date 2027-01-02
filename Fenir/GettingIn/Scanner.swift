import AVFoundation
import SwiftUI
import VisionKit

/// Reads the code that a new Fenir or an invitation shows, and nothing else. What the camera sees isn't kept.
struct Scanner: View {
    let found: (String) -> Void
    /// The camera doesn't work, such as while something else uses it.
    let fails: () -> Void
    let cancel: () -> Void

    /// iOS asks the first time.
    static func isAllowed() async -> Bool { DataScannerViewController.isSupported ? await AVCaptureDevice.requestAccess(for: .video) : false }

    var body: some View {
        Camera(found: found, fails: fails)
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                Text("Point it at the code that your Fenir or an invitation shows.")
                    .font(.fenir(.medium, 16)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Color.raised, in: .rect(cornerRadius: 14))
                    .padding(24)
            }
            .overlay(alignment: .topTrailing) {
                Button(action: cancel) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink).frame(width: 44, height: 44).background(Color.raised, in: .circle)
                }
                .buttonStyle(Press()).accessibilityLabel(Text(.close)).padding(16)
            }
            .background(Color.page)
    }
}

private struct Camera: UIViewControllerRepresentable {
    let found: (String) -> Void
    let fails: () -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        guard !scanner.isScanning else { return }
        // A view can't change another one while it is made itself.
        do { try scanner.startScanning() } catch { Task { context.coordinator.fail() } }
    }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Reads) { scanner.stopScanning() }
    func makeCoordinator() -> Reads { Reads(found, fails) }

    @MainActor final class Reads: NSObject, DataScannerViewControllerDelegate {
        private let found: (String) -> Void
        private let fails: () -> Void
        private var isDone = false
        init(_ found: @escaping (String) -> Void, _ fails: @escaping () -> Void) { (self.found, self.fails) = (found, fails) }

        func fail() {
            if isDone { return }
            isDone = true
            fails()
        }
        func dataScanner(_: DataScannerViewController, becameUnavailableWithError _: DataScannerViewController.ScanningUnavailable) { fail() }

        func dataScanner(_: DataScannerViewController, didAdd added: [RecognizedItem], allItems _: [RecognizedItem]) {
            for case .barcode(let code) in added {
                guard !isDone, let text = code.payloadStringValue else { continue }
                isDone = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                found(text)
            }
        }
    }
}
