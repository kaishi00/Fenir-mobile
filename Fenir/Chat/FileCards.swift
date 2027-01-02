import QuickLook
import SwiftUI

/// What a file at a message can be asked for.
struct FileActs {
    var picture: @MainActor (String) async -> Data? = { _ in nil }
    var open: @MainActor (Attached) async -> Void = { _ in }
}

/// Pictures that were shown lately, decoded.
@MainActor enum Pictures {
    private static let all: NSCache<NSString, UIImage> = {
        let all = NSCache<NSString, UIImage>()
        all.totalCostLimit = 80 << 20
        return all
    }()
    static subscript(_ id: String) -> UIImage? { all.object(forKey: id as NSString) }

    /// Large enough for where it stands, and decoded before it is drawn.
    static func get(_ id: String, _ data: () async -> Data?) async -> UIImage? {
        if let known = self[id] { return known }
        guard let data = await data(), let picture = await Task.detached(operation: { UIImage(data: data)?.preparingForDisplay() }).value else { return nil }
        all.setObject(picture, forKey: id as NSString, cost: Int(picture.size.width * picture.size.height * 4))
        return picture
    }
    /// Nothing of a person is left when they go.
    static func forget() { all.removeAllObjects() }
}

/// One picture. Its place is known before it is there, so nothing moves when it comes.
struct KeptPicture: View {
    let id: String
    let get: @MainActor (String) async -> Data?
    @State private var picture: UIImage?
    @State private var isMissing = false

    var body: some View {
        Color.raised
            .overlay {
                if let picture = picture ?? Pictures[id] { Image(uiImage: picture).resizable().scaledToFill().transition(.opacity) } else if isMissing {
                    Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(Color.quiet)
                }
            }
            .clipped()
            .task(id: id) {
                if picture != nil || Pictures[id] != nil { return }
                // Without a connection it comes when there is one again.
                for wait in [0, 2, 5, 15, 30, 60] {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled { return }
                    if let got = await Pictures.get(id, { await get(id) }) {
                        withAnimation(Motion.quick) { picture = got }
                        return
                    }
                    isMissing = true
                }
            }
    }
}

/// The files of a message. Pictures show, everything else has its name.
struct FileCards: View {
    let files: [Attached]
    let isMine: Bool
    /// What stands under them in small, if nothing else of the message says it.
    var below: String?
    /// They stand in another card, so theirs has to differ from it, and there is less room.
    var isInCard = false
    var acts = FileActs()

    var body: some View {
        let pictures = files.filter(\.isPicture), others = files.filter { !$0.isPicture }
        VStack(alignment: isMine ? .trailing : .leading, spacing: 6) {
            if pictures.count == 1, let one = pictures.first {
                let shape = Self.shape(one), wide = min(260, 320 * shape)
                FileButton(file: one, acts: acts) { KeptPicture(id: one.id, get: acts.picture).frame(width: wide, height: wide / shape).clipShape(.rect(cornerRadius: 18)) }
            } else if !pictures.isEmpty {
                // In rows of up to three, each cut to a square.
                VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                    ForEach(Array(stride(from: 0, to: pictures.count, by: 3)), id: \.self) { from in
                        HStack(spacing: 4) {
                            ForEach(pictures[from..<min(from + 3, pictures.count)]) { one in
                                FileButton(file: one, acts: acts) { KeptPicture(id: one.id, get: acts.picture).frame(width: isInCard ? 92 : 104, height: isInCard ? 92 : 104).clipShape(.rect(cornerRadius: 12)) }
                            }
                        }
                    }
                }
            }
            ForEach(others) { FileLine(file: $0, isInCard: isInCard, acts: acts) }
            if let below { Text(verbatim: below).font(.fenir(.medium, 13.5)).foregroundStyle(Color.quiet) }
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
    }

    /// A very long one is cut, so that it still is something to look at.
    private static func shape(_ file: Attached) -> CGFloat {
        guard let wide = file.wide, let high = file.high, wide > 0, high > 0 else { return 1 }
        return min(3, max(0.5, CGFloat(wide) / CGFloat(high)))
    }
}

/// A file is got when it is pressed, which can take a while.
private struct FileButton<Look: View>: View {
    let file: Attached
    let acts: FileActs
    @ViewBuilder let look: Look
    @State private var isOpening = false

    var body: some View {
        Button {
            guard !isOpening else { return }
            isOpening = true
            Task {
                await acts.open(file)
                isOpening = false
            }
        } label: {
            look.overlay { if isOpening { ProgressView().tint(.white).padding(10).background(.black.opacity(0.45), in: .circle) } }.contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityLabel(Text(verbatim: file.name))
        .accessibilityValue(isOpening ? Text(.opening) : Text(verbatim: ""))
    }
}

private struct FileLine: View {
    let file: Attached
    let isInCard: Bool
    let acts: FileActs

    var body: some View {
        if case .there = file.state { FileButton(file: file, acts: acts) { line } } else { line.accessibilityElement(children: .combine) }
    }

    private var line: some View {
        HStack(spacing: 11) {
            Image(systemName: file.sign).font(.system(size: 18)).foregroundStyle(Color.quiet).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.name).font(.fenir(.medium, 15)).foregroundStyle(file.state == .gone ? Color.quiet : .ink).lineLimit(2).truncationMode(.middle)
                if let about { Text(verbatim: about).font(.fenir(.text, 13.5)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(isInCard ? Color.raisedMore : .raised, in: .rect(cornerRadius: 16))
        .frame(maxWidth: isInCard ? 280 : 300, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var about: String? {
        switch file.state {
        case .gone: String(localized: .deleted)
        case .failed(let why): why
        case .going: String(localized: "On its way")
        case .there: file.size.map { $0.formatted(.byteCount(style: .file)) }
        }
    }
}

extension Attached {
    var sign: String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": "doc.richtext"
        case "jpg", "jpeg", "png", "gif", "webp", "heic": "photo"
        case "mp3", "m4a", "aac", "wav", "ogg", "flac": "waveform"
        case "mp4", "mov", "webm", "mkv", "m4v": "film"
        case "csv", "xlsx": "tablecells"
        case "html", "htm", "svg": "safari"
        default: "doc"
        }
    }
}

/// The system's own page for looking at a file, and for giving it on.
@MainActor final class FileLook: NSObject, QLPreviewControllerDataSource {
    private let file: URL
    private static var open: FileLook?
    private init(_ file: URL) { self.file = file }

    static func show(_ file: URL, _ attached: Attached, over page: UIViewController) {
        guard attached.canBeLookedAt, QLPreviewController.canPreview(file as NSURL) else {
            let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = page.view
            share.popoverPresentationController?.sourceRect = CGRect(x: page.view.bounds.midX, y: page.view.bounds.midY, width: 1, height: 1)
            return page.present(share, animated: true)
        }
        let look = FileLook(file), preview = QLPreviewController()
        preview.dataSource = look
        open = look
        page.present(preview, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { file as NSURL }
}
