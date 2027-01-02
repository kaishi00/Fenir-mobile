import SwiftUI

/// What waits for the person: an approval or a question. At Home it stands on the bot's color, in a chat on its own surface.
struct WaitingCard: View {
    let message: Message
    let bot: Bot
    var atHome = false
    var decide: (Decision) -> Void

    var body: some View {
        switch message.kind {
        case .approval(let approval):
            VStack(alignment: .leading, spacing: 12) {
                title(approval.title)
                if let command = approval.command { Text(verbatim: command)
                    .font(.fenir(.mono, 13))
                    .foregroundStyle(atHome ? Color(uiColor: UIColor(hex: 0xEEF2FF)) : .ink)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(atHome ? Color(uiColor: Look.dark) : .page, in: .rect(cornerRadius: 10))
                    // A command reads from the left everywhere.
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel("Command: \(command)") }
                if let more = approval.more { Text(verbatim: more).font(.fenir(.text, 14)).foregroundStyle(atHome ? bot.color.words : .quiet).fixedSize(horizontal: false, vertical: true) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { buttons(approval) }
                    VStack(alignment: .leading, spacing: 8) { buttons(approval) }
                }
                .disabled(approval.isSaying)
                .opacity(approval.isSaying ? 0.6 : 1)
                if let problem = approval.problem { Text(verbatim: problem).font(.fenir(.medium, 14)).foregroundStyle(atHome ? bot.color.words : .broken) }
            }
        case .question(let question):
            VStack(alignment: .leading, spacing: 12) {
                title(question.title)
                if atHome {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { choices(question, .center) }
                        VStack(spacing: 8) { choices(question, .center) }
                    }
                } else {
                    VStack(spacing: 8) { choices(question, .leading) }
                }
            }
        default:
            EmptyView()
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(atHome ? .fenir(.display, 25) : .fenir(.strong, 17))
            .tracking(atHome ? -0.4 : 0)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func buttons(_ approval: Approval) -> some View {
        ForEach(Array((approval.may + (approval.canDecline ? [.declined] : [])).enumerated()), id: \.element.name) { at, decision in
            CardButton(title: Text(verbatim: approval.says(decision)), bot: bot, atHome: atHome, main: at == 0 && decision != .declined) { decide(decision) }
        }
    }

    private func choices(_ question: Question, _ alignment: Alignment) -> some View {
        ForEach(question.choices, id: \.self) { choice in
            CardButton(title: Text(verbatim: choice), bot: bot, atHome: atHome, wide: alignment) { decide(.choice(choice)) }
        }
    }
}

struct CardButton: View {
    let title: Text
    let bot: Bot
    let atHome: Bool
    var main = false
    var wide: Alignment?
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            title
                .font(.fenir(.strong, 16))
                .multilineTextAlignment(wide == .leading ? .leading : .center)
                .padding(.horizontal, 17).padding(.vertical, 8)
                .frame(maxWidth: wide == nil ? nil : .infinity, minHeight: 46, alignment: wide ?? .center)
                .foregroundStyle(main ? (atHome ? bot.color.color : bot.color.words) : (atHome ? bot.color.words : .ink))
                .background(main ? (atHome ? bot.color.words : bot.color.color) : (atHome ? bot.color.words.opacity(0.14) : .raisedMore), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(Press())
    }
}

struct ComparisonTable: View {
    let rows: [[String]]
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize { list } else { grid }
    }

    /// Four columns don't fit in very large text, so each thing gets its own few lines.
    private var list: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(rows.enumerated().dropFirst()), id: \.offset) { at, row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.first ?? "").font(.fenir(.strong, 17)).foregroundStyle(Color.ink)
                    ForEach(Array(zip(rows[0], row).enumerated().dropFirst()), id: \.offset) { _, pair in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(pair.0).foregroundStyle(Color.quiet)
                            Spacer(minLength: 0)
                            Text(pair.1).foregroundStyle(Color.ink)
                        }
                        .font(.fenir(at == 1 ? .strong : .text, 15))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var grid: some View {
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 18) {
            ForEach(Array(rows.enumerated()), id: \.offset) { at, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                        Text(text)
                            .font(.fenir(at == 1 ? .strong : .text, at == 0 ? 13.5 : 15))
                            .foregroundStyle(at == 0 ? Color.quiet : .ink)
                            .frame(maxWidth: column == 0 ? .infinity : nil, alignment: column == 0 ? .leading : .trailing)
                            .gridColumnAlignment(column == 0 ? .leading : .trailing)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // four columns don't fit in more
        .padding(.vertical, 4)
    }
}

struct GaugeCard: View {
    let gauge: Gauge

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(gauge.value, format: .number.precision(.fractionLength(1))).font(.fenir(.display, 34)).foregroundStyle(Color.ink)
                Text(gauge.unit).font(.fenir(.text, 16)).foregroundStyle(Color.quiet)
            }
            GeometryReader { space in
                let width = space.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.raisedMore)
                    Capsule().fill(Color(uiColor: UIColor(hex: 0x7FDCC4)))
                        .frame(width: width * (share(gauge.normal.upperBound) - share(gauge.normal.lowerBound)))
                        .offset(x: width * share(gauge.normal.lowerBound))
                    Capsule().fill(Color.ink).frame(width: 3, height: 22).offset(x: width * share(gauge.value) - 1.5)
                }
            }
            .frame(height: 10)
            .padding(.vertical, 6)
        }
        .padding(15)
        .background(Color.raised, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 5))
        .accessibilityElement(children: .combine)
    }

    private func share(_ value: Double) -> Double {
        (value - gauge.scale.lowerBound) / (gauge.scale.upperBound - gauge.scale.lowerBound)
    }
}
