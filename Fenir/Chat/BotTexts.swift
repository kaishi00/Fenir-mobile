import SwiftUI

/// What a bot is called, what it is for and how it is. What is written stays here until Fenir has it.
struct TextsPage: View {
    let model: AppModel
    let bot: String
    /// As they were when the person began.
    @State private var was: OwnBot?
    @State private var name = ""
    @State private var job = ""
    @State private var personality = ""
    @State private var isSaving = false
    @State private var problem: String?
    @State private var saved = false
    @FocusState private var isWriting: Bool

    private var own: OwnBot? { model.household.owns[bot] }
    private var change: BotChange? {
        guard let was else { return nil }
        var change = BotChange(), before = BotChange.Was()
        if name != was.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { change.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if job != was.job { (change.instructions, before.instructions) = (job, was.job) }
        if personality != was.personality { (change.personality, before.personality) = (personality, was.personality) }
        if before != BotChange.Was() { change.was = before }
        return change == BotChange() ? nil : change
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                title(.name)
                TextField(String(localized: .name), text: $name).textFieldStyle(.plain).focused($isWriting).modifier(PlaceToWrite())
                title("What it is for")
                TextField("Plan our meals for the week, and end with a shopping list.", text: $job, axis: .vertical).lineLimit(3...).focused($isWriting).modifier(PlaceToWrite())
                title("How it is")
                TextField("Patient, and a little dry. It says so when it disagrees.", text: $personality, axis: .vertical).lineLimit(5...).focused($isWriting).modifier(PlaceToWrite())
                Text("Both go along with every message. A change counts from the next one.").font(.fenir(.text, 14)).foregroundStyle(Color.quiet).padding(.top, 10)
            }
            .padding(.horizontal, 24).padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.raised)
        .navigationTitle(Text("Job and personality"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isSaving { ProgressView() } else { Button(.save, action: save).disabled(change == nil) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let problem {
                Text(verbatim: problem).font(.fenir(.medium, 15)).foregroundStyle(Color.broken).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 12).background(Color.raised)
            }
        }
        // A swipe down isn't meant to throw away what was written.
        .interactiveDismissDisabled(change != nil)
        .navigationBarBackButtonHidden(isSaving)
        .onAppear { if was == nil { begin() } }
        // Changed on another device. What is being written here stays, and Fenir says so when it is saved.
        .onChange(of: own) { _, _ in if change == nil { begin() } }
        .sensoryFeedback(.success, trigger: saved) { _, now in now }
    }

    private func begin() {
        guard let own else { return }
        (was, name, job, personality) = (own, own.name, own.job, own.personality)
    }

    private func title(_ text: LocalizedStringResource) -> some View {
        Text(text).font(.fenir(.strong, 15)).foregroundStyle(Color.quiet).padding(.top, 22).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
    }

    private func save() {
        guard let change, let caring = model.household.caring, !isSaving else { return }
        isSaving = true
        isWriting = false
        problem = nil
        saved = false
        Task {
            do {
                try await caring.change(change, of: bot)
                // What came back counts. Something written meanwhile stays.
                if self.change == change { begin() }
                saved = true
            } catch {
                problem = error.inWords
                AccessibilityNotification.Announcement(error.inWords).post()
            }
            isSaving = false
        }
    }
}

/// A place to write in. Its color is the one that the page under it doesn't have.
struct PlaceToWrite: ViewModifier {
    var color = Color.page
    @FocusState private var isIn: Bool
    func body(content: Content) -> some View {
        content.focused($isIn).font(.fenir(.text, 17)).foregroundStyle(Color.ink).padding(.horizontal, 14).padding(.vertical, 12)
            .background(color, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isIn ? Color.turn : .edge.opacity(0.5), lineWidth: isIn ? 2 : 1) }
    }
}
