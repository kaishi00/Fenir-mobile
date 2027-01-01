import SwiftUI

/// What goes with the message, above its words.
struct AttachedRow: View {
    let model: AppModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.attached) { file in
                    AttachedTile(file: file, picture: { await model.conversation(of: file)?.picture($0) }) {
                        Motion.with(Motion.quick) { model.conversation(of: file)?.detach(file.id) }
                    }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                if model.takesIn > 0 {
                    ProgressView().frame(width: 64, height: 64).background(Color.raisedMore.opacity(0.6), in: .rect(cornerRadius: 14))
                        .accessibilityLabel("Adding what you picked")
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .animation(Motion.quick, value: model.attached.map(\.id))
        }
        .frame(height: AppModel.attachedRow)
    }
}

private struct AttachedTile: View {
    let file: Attached
    let picture: @MainActor (String) async -> Data?
    let drop: () -> Void

    private var problem: String? { if case .failed(let why) = file.state { why } else { nil } }

    var body: some View {
        Group {
            if file.isPicture { KeptPicture(id: file.id, get: picture).frame(width: 64, height: 64) } else {
                HStack(spacing: 9) {
                    Image(systemName: file.sign).font(.system(size: 17)).foregroundStyle(Color.quiet)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: file.name).font(.fenir(.medium, 13.5)).foregroundStyle(Color.ink).lineLimit(problem == nil ? 2 : 1).truncationMode(.middle)
                        if let problem { Text(verbatim: problem).font(.fenir(.text, 12)).foregroundStyle(Color.broken).lineLimit(2) }
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 30)
                .frame(maxWidth: 230, minHeight: 64, maxHeight: 64)
                .background(Color.raisedMore.opacity(0.6))
            }
        }
        .overlay(alignment: .bottom) {
            if let share = file.share {
                GeometryReader { space in Color.turn.frame(width: space.size.width * share) }.frame(height: 3).animation(Motion.quick, value: share)
            }
        }
        .overlay { if problem != nil, file.isPicture { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.broken).padding(6).background(.black.opacity(0.5), in: .circle) } }
        .clipShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: file.name))
        .accessibilityValue(problem.map { Text(verbatim: $0) } ?? file.share.map { Text("\($0.formatted(.percent.precision(.fractionLength(0)))) sent") } ?? Text(verbatim: ""))
        .overlay(alignment: .topTrailing) {
            Button(action: drop) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 21, height: 21).background(.black.opacity(0.6), in: .circle)
                    .frame(width: 36, height: 36, alignment: .topTrailing).padding(3).contentShape(.rect)
            }
            .buttonStyle(Press())
            .accessibilityLabel(Text("Take out \(file.name)"))
        }
    }
}
