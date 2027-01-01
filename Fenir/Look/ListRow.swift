import SwiftUI

/// A row of an open list, in Settings and on a bot's page.
struct ListRow<Picture: View>: View {
    let title: LocalizedStringResource
    let sign: String
    var value: Text?
    /// A thin line above it, where it goes on from another row.
    var line = false
    let press: () -> Void
    @ViewBuilder var picture: () -> Picture

    var body: some View {
        Button(action: press) {
            HStack(spacing: 14) {
                Image(systemName: sign).font(.system(size: 17)).foregroundStyle(Color.quiet).frame(width: 22)
                Text(title).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                    .multilineTextAlignment(.leading)
                // Not a wide frame around the title: that would take half the row from the value.
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    picture()
                    if let value { value.font(.fenir(.text, 15)).foregroundStyle(Color.quiet) }
                }
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(Press())
        .overlay(alignment: .top) {
            if line { Rectangle().fill(Color.edge.opacity(0.34)).frame(height: 1).padding(.leading, 36) }
        }
    }
}

extension ListRow where Picture == EmptyView {
    init(title: LocalizedStringResource, sign: String, value: Text? = nil, line: Bool = false, press: @escaping () -> Void) {
        self.init(title: title, sign: sign, value: value, line: line, press: press) { EmptyView() }
    }
}

/// Says that what was tapped isn't there yet. `taps` counts the taps.
struct NotInThisTest: ViewModifier {
    let taps: Int
    @State private var shows = false
    private let words: LocalizedStringResource = "The pages behind this aren’t in this test"

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if shows {
                    Text(words)
                        .font(.fenir(.medium, 15)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 17).padding(.vertical, 11)
                        .background(Color.raisedMore, in: .rect(cornerRadius: 14))
                        .padding(.bottom, 40)
                        .transition(.opacity.combined(with: .offset(y: 12)))
                }
            }
            .task(id: taps) {
                guard taps > 0 else { return }
                Motion.with(Motion.quick) { shows = true }
                AccessibilityNotification.Announcement(String(localized: words)).post()
                try? await Task.sleep(for: .seconds(1.8))
                if !Task.isCancelled { Motion.with(Motion.quick) { shows = false } }
            }
    }
}
