import SwiftUI
import UIKit

final class GateController: UIHostingController<GateView> {
    init(gate: Gate) {
        super.init(rootView: GateView(gate: gate))
        view.backgroundColor = Look.page
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }
}

/// Getting in. Fenir’s name stands above it all, as no bot has a part in this yet.
struct GateView: View {
    @Bindable var gate: Gate
    @FocusState private var field: Field?
    /// How far, up to where the name above is gone. It goes as a whole, so that it is never seen cut.
    @State private var scrolled: CGFloat = 0
    @State private var scans = false
    @State private var showsAll = false
    private enum Field { case place, name, password, code, newPassword }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Wordmark(thinks: gate.busy != nil).opacity(1 - scrolled / 12).padding(.top, 12).padding(.bottom, 32)
                    page
                        .id(name(of: gate.step))
                        .transition(.opacity.combined(with: .offset(y: 10)))
                }
                .frame(maxWidth: 460, alignment: .leading)
                .padding(.horizontal, 24).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .onScrollGeometryChange(for: CGFloat.self) { min(12, max(0, $0.contentOffset.y + $0.contentInsets.top)) } action: { scrolled = $1 }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.page.ignoresSafeArea())
            // What scrolls fades away below the clock and the way back, and never shows again above them.
            .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    if gate.step != .place {
                        Button { gate.back() } label: {
                            Image(systemName: "chevron.backward").font(.system(size: 18, weight: .medium)).foregroundStyle(Color.ink).frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .buttonStyle(Press()).accessibilityLabel(Text(.back)).accessibilityIdentifier("gate-back").padding(.leading, 8)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background {
                    LinearGradient(stops: [.init(color: .page, location: 0.85), .init(color: .page.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top).allowsHitTesting(false)
                }
            }
            .animation(Motion.isCalm ? nil : Motion.normal, value: gate.step)
            .onChange(of: gate.problem) { _, now in
                guard let now else { return }
                AccessibilityNotification.Announcement(now).post()
                // The keyboard may be over it, and then it looks as if nothing happened.
                Task { withAnimation(Motion.isCalm ? nil : Motion.normal) { scroll.scrollTo("problem", anchor: .bottom) } }
            }
            .onChange(of: gate.step) { _, _ in
                field = nil
                AccessibilityNotification.ScreenChanged().post()
            }
            .onChange(of: gate.nearby.first?.key) { _, first in
                if gate.step == .place, first != nil { AccessibilityNotification.Announcement(String(localized: "A Fenir is in your network.")).post() }
            }
            .animation(Motion.isCalm ? nil : Motion.normal, value: gate.nearby)
            .animation(Motion.isCalm ? nil : Motion.normal, value: showsAll)
            // iOS asks for the network at home then, on the page that says what for.
            .task(id: gate.step == .place) { if gate.step == .place { await gate.lookNearby() } }
            .sheet(isPresented: $scans) {
                Scanner { scans = false; gate.take($0) } fails: { scans = false; gate.cantScan() } cancel: { scans = false }
            }
        }
    }

    /// Two people's invitations are the same page.
    private func name(of step: Gate.Step) -> String { if case .join = step { "join" } else { "\(step)" } }

    @ViewBuilder private var page: some View {
        if gate.step != .place, let late = gate.late { words(Text(verbatim: late)).padding(.bottom, 8) }
        switch gate.step {
        case .place:
            title("Where’s your Fenir?")
            if let told = gate.told { words(Text(verbatim: told)).padding(.bottom, 8) }
            words(gate.nearby.isEmpty ? Text("It runs on a computer at home. Type its address, or paste the link of an invitation.") : Text("Choose it here, type its address, or paste the link of an invitation."))
            around
            entry(.address, $gate.place, .place, prompt: "fenir.local", kind: .URL, content: .URL, go: gate.find)
            button(.goOn, .looking, go: gate.find)
            quietly("Scan its code") {
                field = nil
                Task { if await Scanner.isAllowed() { scans = true } else { gate.cantScan() } }
            }
            quietly("I don’t have one yet") { gate.go(to: .none) }
        case .none:
            title("Fenir needs a home")
            words(Text("This app is the way to it. Fenir itself lives on a computer of yours, and your chats stay there. Any computer that can stay on will do. When it sleeps, so does Fenir."))
            button("Look around first", .looking, go: gate.lookAround)
        case .new:
            title("This Fenir is new")
            words(Text("Nobody has set it up yet. Its computer shows a code. Type it here, so only someone at that computer can take it over."))
            entry("Set-up code", $gate.code, .code, capitals: .characters, go: gate.useSetUpCode)
            button(.goOn, .checking, go: gate.useSetUpCode)
            quietly("I’ve set it up already", go: gate.find)
        case .yourself:
            title("Who are you?")
            words(Text("You look after this Fenir: you add its models and invite people."))
            entry(.name, $gate.name, .name, content: .username, capitals: .words) { field = .newPassword }
            secret("Choose a password", $gate.newPassword, .newPassword, .newPassword, go: gate.setUp)
            Text(length).font(.fenir(.text, 14)).foregroundStyle(Color.quiet).padding(.top, 6)
            button("Set up your Fenir", .checking, go: gate.setUp)
        case .signIn:
            title("Sign in")
            entry(.name, $gate.name, .name, content: .username, capitals: .words) { field = .password }
            secret(.password, $gate.password, .password, .password, go: gate.signIn)
            button("Sign in", .checking, go: gate.signIn)
            quietly("Forgot your password?") { gate.go(to: .forgot) }
        case .forgot:
            title("A new password")
            words(Text("It can only be reset on the computer where Fenir runs. Whoever looks after it runs this there, and gives you what it prints. That works once, for one hour."))
            Text(verbatim: "pnpm fenir-server reset-password \(Gate.forShell(gate.name))")
                .font(.fenir(.mono, 14)).foregroundStyle(Color.ink)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.raised, in: .rect(cornerRadius: 12))
                .environment(\.layoutDirection, .leftToRight)
                .padding(.top, 16)
            button("I have a code", .checking) { gate.go(to: .code) }
        case .code:
            title("Your code")
            words(Text("The one from Fenir’s computer, or from whoever invited you."))
            entry(.code, $gate.code, .code, content: .oneTimeCode, capitals: .characters, go: gate.useCode)
            button(.goOn, .checking, go: gate.useCode)
        case .join(let name, let by):
            if let by {
                title("\(by) invited you, \(name)")
                words(Text("Fenir is the assistant for this household. You get bots and chats of your own, and in Fenir nobody else can open them, not even \(by)."))
            } else {
                title("A new password, \(name)")
                words(Text("Your other devices are signed out when you save it. Your chats stay as they are."))
            }
            secret("New password", $gate.newPassword, .newPassword, .newPassword, go: gate.join)
            Text(length).font(.fenir(.text, 14)).foregroundStyle(Color.quiet).padding(.top, 6)
            if by == nil { button("Save and sign in", .checking, go: gate.join) } else { button(.join, .checking, go: gate.join) }
        }
    }

    /// Those that say in the network at home that they are there.
    @ViewBuilder private var around: some View {
        if !gate.nearby.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("In your network").font(.fenir(.medium, 15)).foregroundStyle(Color.quiet).accessibilityAddTraits(.isHeader)
                // One that was switched off without a word stays announced for a while. The address below stays in reach.
                ForEach(showsAll ? gate.around : Array(gate.around.prefix(3))) { one in
                    Button { field = nil; gate.choose(one) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: one.name).font(.fenir(.strong, 17)).foregroundStyle(Color.ink).lineLimit(2)
                                if gate.knows(one) { Text("The one from last time").font(.fenir(.text, 15)).foregroundStyle(Color.quiet) } else if one.isFresh { Text("New, not set up yet").font(.fenir(.text, 15)).foregroundStyle(Color.quiet) }
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.quiet).accessibilityHidden(true)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                        .background(Color.raised, in: .rect(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.edge.opacity(0.5), lineWidth: 1) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(Press()).disabled(gate.busy != nil).accessibilityIdentifier("gate-nearby")
                }
                if !showsAll, gate.nearby.count > 3 {
                    quietly("Show all \(gate.nearby.count)") { showsAll = true }
                }
            }
            .padding(.top, 20)
            .transition(.opacity.combined(with: .offset(y: 10)))
        }
    }

    private var length: LocalizedStringResource {
        gate.newPassword.count >= Gate.shortest ? "That is long enough" : "At least \(Gate.shortest) characters"
    }

    private func title(_ text: LocalizedStringResource) -> some View {
        Text(text).font(.fenir(.display, 34)).tracking(-0.8).foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func words(_ text: Text) -> some View {
        text.font(.fenir(.text, 17)).foregroundStyle(Color.quiet).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    private func entry(_ label: LocalizedStringResource, _ text: Binding<String>, _ which: Field, prompt: String = "", kind: UIKeyboardType = .default, content: UITextContentType? = nil, capitals: TextInputAutocapitalization = .never, go: @escaping () -> Void) -> some View {
        labeled(label, which) {
            TextField(text: text, prompt: Text(verbatim: prompt).foregroundStyle(Color.quiet.opacity(0.6))) { Text(label) }
                .keyboardType(kind).textInputAutocapitalization(capitals)
        }
        .textContentType(content)
        .autocorrectionDisabled()
        .onSubmit(go)
    }

    private func secret(_ label: LocalizedStringResource, _ text: Binding<String>, _ which: Field, _ content: UITextContentType, go: @escaping () -> Void) -> some View {
        labeled(label, which) { SecureField(text: text, prompt: Text(verbatim: "")) { Text(label) } }
            .textContentType(content)
            .onSubmit(go)
    }

    private func labeled(_ label: LocalizedStringResource, _ which: Field, @ViewBuilder _ input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.fenir(.medium, 15)).foregroundStyle(Color.quiet).accessibilityHidden(true)
            input()
                .font(.fenir(.text, 18)).foregroundStyle(Color.ink).tint(.turn)
                .focused($field, equals: which)
                .accessibilityIdentifier("gate-\(which)")
                .padding(.horizontal, 14).frame(minHeight: 52)
                .background(Color.raised, in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(field == which ? Color.turn : .edge.opacity(0.5), lineWidth: field == which ? 2 : 1) }
                .contentShape(.rect)
                .onTapGesture { field = which }
        }
        .padding(.top, 18)
    }

    /// What went wrong stands above it, next to what it is about, and the keyboard leaves room for that.
    @ViewBuilder private func button(_ title: LocalizedStringResource, _ busy: LocalizedStringResource, go: @escaping () -> Void) -> some View {
        if let problem = gate.problem {
            Text(verbatim: problem).font(.fenir(.medium, 15)).foregroundStyle(Color.broken)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 14).padding(.bottom, 8)
                .accessibilityIdentifier("gate-problem").id("problem")
        }
        Button(action: go) {
            HStack(spacing: 10) {
                if gate.busy != nil { Sign(activity: .thinks, size: 16, tint: .page) }
                Text(gate.busy == nil ? title : busy).font(.fenir(.strong, 17))
            }
            .foregroundStyle(Color.page)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.ink, in: .mainButton)
        }
        .buttonStyle(Press())
        .disabled(gate.busy != nil)
        .accessibilityIdentifier("gate-go")
        .padding(.top, 24)
    }

    private func quietly(_ title: LocalizedStringResource, go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(title).font(.fenir(.medium, 16)).foregroundStyle(Color.turn).frame(minHeight: 48).contentShape(.rect) }
            .buttonStyle(Press())
            .disabled(gate.busy != nil)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }
}
