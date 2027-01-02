import SwiftUI

/// Tasks in the chat that they belong to. One line is one task: its name, and beside it how it is. More than a few are one
/// line that opens to all of them, and one that needs the person is there either way.
struct TaskLines: View {
    let lines: [TaskLine]
    var isOpen = false
    var acts = FileActs()
    var act: (RowAction) -> Void = { _ in }

    private var folds: Bool { lines.count > TaskLine.most }
    private var shown: [TaskLine] { !folds || isOpen ? lines : lines.filter { $0.status?.needsPerson == true } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if folds {
                Button { act(.unfold) } label: {
                    row(Text("\(lines.count) tasks"), Text(verbatim: TaskLine.counts(lines)).foregroundStyle(Color.quiet)) {
                        Image(systemName: "chevron.down").rotationEffect(.degrees(isOpen ? 180 : 0)).animation(Motion.isCalm ? nil : Motion.quick, value: isOpen)
                    }
                }
                .buttonStyle(Press())
                .accessibilityElement(children: .combine)
                .accessibilityValue(isOpen ? Text("All are shown") : Text("They are folded"))
                .accessibilityHint(isOpen ? Text("Folds them") : Text("Shows all of them"))
                .accessibilityIdentifier("all tasks")
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, line in one(line).transition(.opacity) }
            // While they are folded, what they made is still there to open.
            if folds, !isOpen {
                let made = shown.reduce(into: lines.flatMap(\.files)) { all, line in all.removeAll { line.files.contains($0) } }
                if !made.isEmpty { FileCards(files: made, isMine: false, isInCard: true, acts: acts).padding(.vertical, 8) }
            }
        }
        // A name that needs two lines has them, or what stands beside it would be cut off.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 15)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.raised, in: .rect(cornerRadius: 18))
    }

    @ViewBuilder private func one(_ line: TaskLine) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let label = VStack(alignment: .leading, spacing: 3) {
                row(Text(verbatim: line.title), line.status.map { Text(verbatim: $0.words).font(.fenir($0.needsPerson ? .strong : .medium, 14)).foregroundStyle(color($0)) }) {
                    if line.task != nil { Image(systemName: "chevron.forward") }
                }
                if !line.text.isEmpty {
                    let asks = line.status?.needsPerson == true
                    // A question is there as a whole. Why one failed can be long, and the task has all of it.
                    Text(verbatim: line.text).font(.fenir(.text, 15)).foregroundStyle(asks ? Color.ink : .quiet).lineSpacing(2).lineLimit(asks ? nil : 4).padding(.bottom, 10)
                }
            }
            .multilineTextAlignment(.leading)
            if let task = line.task {
                Button { act(.open(task)) } label: { label }
                    .buttonStyle(Press())
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the task")
            } else { label.accessibilityElement(children: .combine) }
            if !line.report.isEmpty { Text(verbatim: line.report).font(.fenir(.text, 17)).foregroundStyle(Color.ink).lineSpacing(3).padding(.bottom, 12) }
            if !line.files.isEmpty { FileCards(files: line.files, isMine: false, isInCard: true, acts: acts).padding(.bottom, 10) }
        }
    }

    private func row(_ name: Text, _ status: Text?, @ViewBuilder sign: () -> some View) -> some View {
        HStack(spacing: 10) {
            let name = name.font(.fenir(.strong, 16)).foregroundStyle(Color.ink)
            Group { if let status { Text("\(name) · \(status.font(.fenir(.medium, 14)))") } else { name } }
                .foregroundStyle(Color.quiet)
                .frame(maxWidth: .infinity, alignment: .leading)
            sign().font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private func color(_ status: TaskStatus) -> Color {
        switch status {
        case .failed: .broken
        case .running: .working
        case .outOfTokens, .needsApproval, .needsYou: .ink
        default: .quiet
        }
    }
}
