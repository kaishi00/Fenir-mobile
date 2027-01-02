import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The system's own pages for picking something. Fenir gets only what the person picks there.
@MainActor final class Picking: NSObject {
    /// `count` and how to get them, which can take long for a picture that is only in iCloud.
    private let picked: (Int, @escaping () async -> (files: [Picked], failed: Int)) -> Void
    private static var open: Picking?

    private init(_ picked: @escaping (Int, @escaping () async -> (files: [Picked], failed: Int)) -> Void) { self.picked = picked }

    /// `onePicture`: one, or one film.
    static func show(_ from: PickFrom, over page: UIViewController, onePicture: Bool = false, picked: @escaping (Int, @escaping () async -> (files: [Picked], failed: Int)) -> Void) {
        let picking = Picking(picked)
        let picker: UIViewController
        switch from {
        case .photos:
            var how = PHPickerConfiguration()
            how.selectionLimit = onePicture ? 1 : 0
            if onePicture { how.filter = .any(of: [.images, .videos]) } else { how.selection = .ordered }
            how.preferredAssetRepresentationMode = .current // as it is, not made anew for an older device
            let photos = PHPickerViewController(configuration: how)
            photos.delegate = picking
            picker = photos
        case .camera:
            let camera = UIImagePickerController()
            camera.sourceType = .camera
            camera.delegate = picking
            picker = camera
        case .files:
            let files = UIDocumentPickerViewController(forOpeningContentTypes: onePicture ? [.image, .movie] : [.item], asCopy: true)
            files.allowsMultipleSelection = !onePicture
            files.delegate = picking
            picker = files
        }
        picker.presentationController?.delegate = picking
        open = picking
        page.present(picker, animated: true)
    }

    /// Of Fenir's own, since what the system gives is gone a moment later.
    private nonisolated static func ours() -> URL { FileManager.default.temporaryDirectory.appending(path: "picked-\(UUID().uuidString)") }

    private static func take(_ provider: NSItemProvider) async -> Picked? {
        // A Live Photo also has a film. Its picture is what people mean.
        guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) ?? provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .movie) == true }) else { return nil }
        let name = provider.suggestedName
        return await withCheckedContinuation { done in
            provider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable file, _ in
                let to = ours()
                guard let file, (try? FileManager.default.moveItem(at: file, to: to)) ?? (try? FileManager.default.copyItem(at: file, to: to)) != nil else { return done.resume(returning: nil) }
                var all = name ?? file.deletingPathExtension().lastPathComponent
                if (all as NSString).pathExtension.isEmpty, !file.pathExtension.isEmpty { all += ".\(file.pathExtension.lowercased())" }
                done.resume(returning: Picked(file: to, name: all))
            }
        }
    }
}

extension Picking: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        Self.open = nil
        let providers = results.map(\.itemProvider)
        if providers.isEmpty { return }
        picked(providers.count) {
            var all: [Picked] = []
            for provider in providers { if let one = await Self.take(provider) { all.append(one) } }
            return (all, providers.count - all.count)
        }
    }
}

extension Picking: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        Self.open = nil
        guard let photo = info[.originalImage] as? UIImage else { return }
        let name = String(localized: .photo) + ".jpg"
        picked(1) {
            await Task.detached(priority: .userInitiated) {
                let to = Self.ours()
                guard let data = photo.jpegData(compressionQuality: 0.9), (try? data.write(to: to)) != nil else { return ([], 1) }
                return ([Picked(file: to, name: name)], 0)
            }.value
        }
    }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        Self.open = nil
    }
}

extension Picking: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Self.open = nil
        if urls.isEmpty { return }
        picked(urls.count) {
            await Task.detached(priority: .userInitiated) {
                let all = urls.compactMap { file -> Picked? in
                    let to = Self.ours()
                    return (try? FileManager.default.moveItem(at: file, to: to)).map { Picked(file: to, name: file.lastPathComponent) }
                }
                return (all, urls.count - all.count)
            }.value
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Self.open = nil }
}

extension Picking: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { Self.open = nil }
}
