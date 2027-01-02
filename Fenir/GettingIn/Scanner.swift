import AVFoundation
import SwiftUI
import VisionKit

/// Reads the code that a new Fenir or an invitation shows, and nothing else. What the camera sees isn't kept.
struct Scanner: View {
    let found: (String) -> Void
    let cancel: () -> Void

    /// iOS asks the first time.
    static func isAllowed() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) && DataScannerViewController.isSupported }

    var body: some View {
        Camera(found: found)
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

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }
    func updateUIViewController(_: DataScannerViewController, context _: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Reads) { scanner.stopScanning() }
    func makeCoordinator() -> Reads { Reads(found) }

    @MainActor final class Reads: NSObject, DataScannerViewControllerDelegate {
        private let found: (String) -> Void
        private var isDone = false
        init(_ found: @escaping (String) -> Void) { self.found = found }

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
