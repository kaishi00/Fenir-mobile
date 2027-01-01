import Observation
import SwiftUI

@MainActor @Observable final class WorkState {
    var steps: [Step] = []
    /// None of them is going on right now.
    var isBetween = false
    /// Why nothing goes on.
    var waitsFor: String?

    func show(_ answer: Answer) {
        (steps, isBetween, waitsFor) = (answer.steps, answer.isBetweenSteps, answer.waitsFor)
    }

    /// The answer has begun, so all this goes.
    var isOver = false
}

/// What a bot is at, beside its face: what it has done, what it does now, and the thing itself.
/// It always has the same height, so nothing above it moves while the bot works.
struct WorkNote: View {
    let state: WorkState

    private struct Bead: Identifiable {
        let id: Int
        let kind: Step.Kind
        var count: Int
    }

    /// Finished steps, the same kind in a row as one with a number.
    private var beads: [Bead] {
        var beads: [Bead] = []
        for (at, step) in state.steps.dropLast(state.isBetween ? 0 : 1).enumerated() {
            if beads.last?.kind == step.kind { beads[beads.count - 1].count += 1 } else { beads.append(Bead(id: at, kind: step.kind, count: 1)) }
        }
        return beads
    }

    var body: some View {
        let now = state.isBetween || state.waitsFor != nil ? nil : state.steps.last
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ForEach(beads) { bead in
                    HStack(spacing: 3) {
                        Image(systemName: bead.kind.sign).font(.system(size: 11, weight: .medium))
                        if bead.count > 1 { Text("\(bead.count)").font(.fenir(.medium, 12)).contentTransition(.numericText()) }
                    }
                    .padding(.horizontal, 7).frame(height: 21)
                    .background(Color.raisedMore, in: .capsule)
                    .transition(.offset(y: 26).combined(with: .scale(scale: 0.4)).combined(with: .opacity))
                }
            }
            .frame(height: 21)
            .animation(Motion.isCalm ? nil : Motion.bounce, value: state.steps.count)
            HStack(spacing: 7) {
                Sign(activity: state.waitsFor != nil ? .needsYou : now == nil ? .thinks : .works(""), size: 15)
                rolling(state.waitsFor ?? now?.purpose ?? String(localized: .thinking), .fenir(.medium, 14.5), .working)
            }
            if let now, !now.detail.isEmpty { rolling(now.detail, .fenir(.text, 13), .quiet).padding(.leading, 22) }
        }
        .foregroundStyle(Color.quiet)
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .offset(x: state.isOver ? -16 : 0)
        .opacity(state.isOver ? 0 : 1)
        .animation(.easeOut(duration: 0.11), value: state.isOver)
    }

    /// A new line rolls in from below while the old one leaves upward.
    private func rolling(_ text: String, _ font: Font, _ color: Color) -> some View {
        ZStack(alignment: .leading) {
            Text(text).font(font).foregroundStyle(color)
                .id(text)
                .transition(.asymmetric(
                    insertion: .offset(y: 11).combined(with: .opacity).animation(.easeOut(duration: 0.24).delay(0.07)),
                    removal: .offset(y: -9).combined(with: .opacity).animation(.easeIn(duration: 0.15))))
        }
        .animation(Motion.isCalm ? nil : .default, value: text)
    }
}

extension Step.Kind {
    var sign: String {
        switch self {
        case .search: "magnifyingglass"
        case .read: "doc.text"
        case .run: "terminal"
        case .browse: "globe"
        case .recall: "bookmark"
        case .other: "wrench.and.screwdriver"
        }
    }
}
