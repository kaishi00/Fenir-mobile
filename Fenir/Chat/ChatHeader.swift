import Observation
import SwiftUI

@MainActor @Observable final class ChatHeaderState {
    /// Someone reads back, so the face makes room.
    var tucked = false
    /// The chat has come in, so the face is in its place.
    var arrived = true
    /// Counts the messages that landed. The face takes note of each.
    var landed = 0
}

/// The bot's place: one slim row in its color, with its face over the lower edge.
struct ChatHeader: View {
    nonisolated static let row: CGFloat = 46
    nonisolated static let overhang: CGFloat = 26
    /// Where the face is when it hangs over the edge.
    nonisolated static func face(_ safeTop: CGFloat) -> CGRect { CGRect(x: 54, y: safeTop - 2, width: 70, height: 70) }

    let conversation: Conversation
    let state: ChatHeaderState
    let safeTop: CGFloat
    let goHome: () -> Void
    let openBot: () -> Void
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let bot = conversation.bot
        ZStack(alignment: .topLeading) {
            // Words are gone before they reach the middle of the face. With the face tucked in, only the edge is soft.
            LinearGradient(stops: [.init(color: .page, location: 0.66), .init(color: .page.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 32 + (state.tucked ? 10 : Self.overhang + 16))
                .offset(y: safeTop + Self.row - 32)
                .animation(.easeOut(duration: 0.28), value: state.tucked)
                .allowsHitTesting(false)
            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 8, bottomTrailingRadius: 30, topTrailingRadius: 0)
                .fill(bot.color.color)
                .frame(height: safeTop + Self.row)
            Button(action: goHome) {
                Image(systemName: conversation.beside == nil ? "house" : "chevron.backward").font(.system(size: 19)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(Press())
            .accessibilityLabel(conversation.beside == nil ? Text(.home) : Text(.back))
            .foregroundStyle(bot.color.words)
            .padding(.leading, 8)
            .padding(.top, safeTop - 4)
            // The face and the name are one button, for the bot's own page.
            Button(action: openBot) { who }
                .buttonStyle(Press())
                .accessibilityLabel(Text(verbatim: conversation.beside?.title ?? bot.name))
                .accessibilityValue(state(bot))
                .accessibilityHint("Opens its page")
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("bot-page")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func state(_ bot: Bot) -> String {
        conversation.isOffline ? String(localized: "No connection") : conversation.beside.map { conversation.activity == .rests ? $0.inShort : conversation.activity.words(role: bot.role) } ?? conversation.activity.words(role: bot.role)
    }

    private var who: some View {
        let bot = conversation.bot
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 2) {
                Color.clear.frame(width: 122, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: conversation.beside?.title ?? bot.name).font(.fenir(.display, conversation.beside == nil ? 21 : 18)).tracking(-0.2)
                    HStack(spacing: 6) {
                        if !conversation.isOffline { Sign(activity: conversation.activity, size: 14, tint: bot.color.words) }
                        Text(state(bot)).font(.fenir(.medium, 13.5))
                            .id(state(bot))
                            // One word leaves before the next one comes, or they stand on each other.
                            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.08)), removal: .opacity.animation(.easeOut(duration: 0.08))))
                    }
                    .animation(.easeOut(duration: 0.2), value: conversation.activity)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: 44)
                Spacer(minLength: 16)
            }
            .foregroundStyle(bot.color.words)
            .padding(.leading, 8)
            .padding(.top, safeTop - 4)
            Avatar(bot: bot, size: 70, activity: conversation.activity, awake: true, moves: true)
                .background { Cut().fill(Color.page).padding(state.tucked ? 0 : -4) }
                .scaleEffect(state.tucked ? 0.6 : state.arrived ? 1 : 0.6, anchor: .top)
                .offset(x: 54, y: safeTop - 2 + (state.tucked ? -1 : state.arrived ? 0 : -22))
                .animation(.timingCurve(0.2, 0.8, 0.25, 1, duration: 0.28), value: state.tucked)
                .phaseAnimator([0.0, 6.0, 0.0], trigger: state.landed) { view, dip in
                    view.offset(y: calm ? 0 : dip)
                } animation: { dip in dip > 0 ? .easeOut(duration: 0.14) : .easeInOut(duration: 0.22) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Touch(safeTop: safeTop))
    }
}

/// The row right of Home, and all of the face.
private struct Touch: Shape {
    let safeTop: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path(CGRect(x: 54, y: safeTop - 4, width: max(0, rect.width - 54), height: ChatHeader.row + 4))
        path.addRect(ChatHeader.face(safeTop))
        return path
    }
}
