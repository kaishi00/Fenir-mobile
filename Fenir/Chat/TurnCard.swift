import SwiftUI

/// Under a message that waits for the bot: why, and what can be done with it.
struct TurnCard: View {
    let turn: InQueue
    let bot: Bot
    let act: (InQueue.Act) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 4) {
                Text(verbatim: turn.words(bot.name)).font(.fenir(.medium, 13.5)).foregroundStyle(Color.quiet).multilineTextAlignment(.trailing)
                if turn.doing == nil {
                    Menu {
                        ForEach(turn.ways, id: \.self) { way in
                            Button { act(.go(way)) } label: { Text(way.name); Text(way.does) }
                        }
                        if turn.canEdit { Button { act(.edit) } label: { Label(.editMessage, systemImage: "pencil") } }
                        Button(role: .destructive) { act(.remove) } label: { Label(.removeMessage, systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.quiet).frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel(Text("What to do with this message"))
                }
            }
            .frame(minHeight: 44)
            .padding(.vertical, -8) // what can be pressed is higher than what is seen
            if let problem = turn.problem { Text(verbatim: problem).font(.fenir(.text, 15)).foregroundStyle(Color.broken).multilineTextAlignment(.trailing).padding(.bottom, 8) }
            if turn.isHeld, turn.doing == nil { CardButton(title: Text(.send), bot: bot, atHome: false, main: true) { act(.send) } }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
