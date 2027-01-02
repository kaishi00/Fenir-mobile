import SwiftUI

/// The first page of Settings: the person in a place of their own, then an open list.
/// The example shows all that is designed. Its rows lead nowhere, and say so.
struct SettingsView: View {
    let model: AppModel
    /// Where it opens.
    @State var path: [SettingsPlace] = []
    let close: () -> Void
    /// A page behind one of its rows is open, or none any more.
    var deeper: (Bool) -> Void = { _ in }
    @AppStorage(Brightness.key) private var brightness = Brightness.automatic
    @State private var scrolled: CGFloat = 0
    @State private var noteCount = 0
    @State private var triesAway = false
    @State private var asksToLeave = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.openURL) private var openURL
    /// The languages Fenir is there in. iOS has the choice for each app itself, as soon as there are two.
    private var languages: [String] { Bundle.main.localizations.filter { $0 != "Base" } }
    private var language: String {
        let now = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: now).localizedString(forIdentifier: now) ?? now
    }

    var body: some View {
        NavigationStack(path: $path) {
            list.toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: SettingsPlace.self) { place in
                    switch place {
                    case .about: AboutPage(model: model)
                    case .bots: BotOrderPage(model: model)
                    case .devices: DevicesPage(model: model)
                    case .notifications: NotificationsPage()
                    case .look: LookPage()
                    case .sending: SendingPage(model: model)
                    case .tokens: TokensPage(model: model)
                    case .people: PeoplePage(model: model)
                    case .accounts: ModelAccountsPage(model: model) { path.append($0) }
                    case .account(let id): AccountPage(model: model, id: id)
                    case .chatgpt: ChatGPTPage(model: model)
                    case .claude: ClaudePage(model: model)
                    case .addKey(let provider): AddKeyPage(model: model, provider: provider)
                    case .addAddress: AddAddressPage(model: model)
                    case .web: WebPage(model: model) { path.append(.webService($0)) }
                    case .webService(let service): WebServicePage(model: model, service: service)
                    }
                }
        }
        .tint(.turn)
        .onChange(of: path) { _, now in deeper(!now.isEmpty) }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: model.safeTop + 160 + 12)
                if model.household.isExample { example } else { real }
                Color.clear.frame(height: 80)
            }
            .padding(.horizontal, 24)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(FoldBehavior())
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in scrolled = y }
        .overlay(alignment: .top) { header(SettingsFold(scrolled: scrolled, top: model.safeTop, width: model.width)) }
        .background(Color.page)
        .ignoresSafeArea() // the model has it
        .modifier(NotInThisTest(taps: noteCount))
        .accessibilityAction(.escape, close)
        .sheet(isPresented: $triesAway) { AwayTrialView() }
    }

    /// Only what is true. More comes here as it is built.
    @ViewBuilder private var real: some View {
        row("About you", "person", go: { path = [.about] }) { EmptyView() }
        if model.conversations.count > 1 { row("Order of your bots", "arrow.up.arrow.down", line: true, go: { path = [.bots] }) { EmptyView() } }
        row("Devices & password", "iphone", line: true, go: { path = [.devices] }) { EmptyView() }
        section(.preferences)
        row(.notifications, "bell", value: Text(Notices.shared.state == .on ? .notificationsOn : .notificationsOff), go: { path = [.notifications] }) { EmptyView() }
        row(.appearance, "circle.lefthalf.filled", value: Text(brightness.name), line: true, go: { path = [.look] }) { EmptyView() }
        row("Default send action", "arrow.up", value: Text(model.household.usualWay.name), line: true, go: { path = [.sending] }) { EmptyView() }
        if languages.count > 1 {
            row(.language, "character.bubble", value: Text(verbatim: language), line: true, go: { openURL(URL(string: UIApplication.openSettingsURLString)!) }) { EmptyView() }
        }
        section("AI & usage")
        row("Model accounts", "cpu", go: { path = [.accounts] }) { EmptyView() }
        row("Web search", "globe", line: true, go: { path = [.web] }) { EmptyView() }
        row("Token usage", "chart.bar", line: true, go: { path = [.tokens] }) { EmptyView() }
        section("Household & connection")
        row(.people, "person.2", go: { path = [.people] }) { EmptyView() }
        row("Your Fenir", "house", value: Text(verbatim: model.household.address ?? ""), line: true)
        row(.connection, "wifi", value: model.household.isOffline ? Text("No connection") : Text(.connected), line: true)
        row("Try reaching it from outside", "point.topleft.down.to.point.bottomright.curvepath", line: true, go: { triesAway = true }) { EmptyView() }
        leave("Sign out") { asksToLeave = true }
            .confirmationDialog("Sign out on this phone?", isPresented: $asksToLeave, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { model.household.signOut?() }
            } message: {
                if unsent > 0 { Text("Something you wrote hasn’t been sent yet, and would be gone.") } else { Text("Your chats stay in Fenir, and nothing of them stays on this phone.") }
            }
    }

    private var unsent: Int { model.household.unsent() }

    private func leave(_ title: LocalizedStringResource, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Text(title).font(.fenir(.medium, 17)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: 48)
                .background(Color.raised, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(Press())
        .padding(.top, 28)
        .accessibilityIdentifier("sign-out")
    }

    @ViewBuilder private var example: some View {
        row("About you", "person")
        row("Devices & password", "iphone", value: Text(3, format: .number), line: true)
        section(.preferences)
        row(.notifications, "bell", value: Text(.notificationsOn))
        row(.appearance, "circle.lefthalf.filled", value: Text(.automaticLook), line: true) {
            HStack(spacing: -5) {
                Cut().fill(Color(uiColor: Look.iris)).frame(width: 16, height: 16).offset(y: -2)
                Cut().fill(Color(uiColor: Look.ice)).frame(width: 16, height: 16).offset(y: 3)
            }
        }
        if languages.count > 1 {
            row(.language, "character.bubble", value: Text(verbatim: language), line: true, go: { openURL(URL(string: UIApplication.openSettingsURLString)!) }) { EmptyView() }
        }
        row("Default send action", "arrow.up", value: Text(.steer), line: true)
        section("AI & usage")
        broken
        row("Web search", "globe", value: Text(verbatim: "Parallel"))
        row("Token usage", "chart.bar", value: Text(1_000_000, format: .number.notation(.compactName).precision(.fractionLength(1))), line: true) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array([12, 15, 9, 14, 17, 13, 10].enumerated()), id: \.offset) { at, height in
                    RoundedRectangle(cornerRadius: 1).fill(at == 6 ? Color.ink : .quiet.opacity(0.55)).frame(width: 3, height: CGFloat(height))
                }
            }
        }
        section("Household & connection")
        row(.people, "person.2", value: Text(2, format: .number))
        row("Remote access", "point.topleft.down.to.point.bottomright.curvepath", value: Text(.automaticAccess), line: true, go: { triesAway = true }) { EmptyView() }
        if let end = model.household.signOut { leave("Leave the example", press: end) }
    }

    private func header(_ fold: SettingsFold) -> some View {
        let person = model.household.person
        return ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: fold.sharpCorner, bottomTrailingRadius: fold.roundCorner, topTrailingRadius: 0)
                .fill(Color.raised)
            VStack(alignment: .leading, spacing: 3) {
                Text(person.name).font(.fenir(.display, 32)).tracking(-0.8).foregroundStyle(Color.ink)
                Text(person.role).font(.fenir(.text, 16)).foregroundStyle(Color.quiet).opacity(calm ? 1 : fold.roleOpacity)
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(width: max(0, fold.width - 118 - 24), height: 76, alignment: .leading)
            .offset(x: 118, y: fold.top + 58 + (calm ? -fold.scrolled : fold.nameShift))
            .opacity(calm ? max(0, 1 - fold.share * 1.6) : fold.nameOpacity)
            .accessibilityElement(children: .combine)
            Text(person.initial)
                .font(.custom(Lettering.Face.display.rawValue, fixedSize: 34))
                .foregroundStyle(Color.page)
                .frame(width: 76, height: 76)
                .background(Color.ink, in: .circle)
                .scaleEffect(calm ? 1 : fold.circle / 76 * fold.circleStretch)
                .position(calm ? CGPoint(x: 62, y: fold.top + 96 - fold.scrolled) : fold.circleCenter)
                .opacity(calm ? max(0, 1 - fold.share * 1.6) : 1)
                .accessibilityHidden(true)
            Text(.settings).font(.fenir(.strong, 17)).foregroundStyle(Color.ink)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: fold.width, height: 44)
                .offset(y: fold.top)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(height: fold.height, alignment: .top)
        .clipped()
        .allowsHitTesting(false)
        .overlay(alignment: .topLeading) {
            Button(action: close) {
                Image(systemName: "chevron.backward").font(.system(size: 18, weight: .medium)).foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(Press())
            .accessibilityLabel(Text(.back))
            .accessibilityIdentifier("settings-back")
            .padding(.leading, 8)
            .padding(.top, fold.top)
        }
    }

    private func section(_ title: LocalizedStringResource) -> some View {
        Text(title).font(.fenir(.display, 20)).tracking(-0.2).foregroundStyle(Color.ink)
            .padding(.top, 26).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ title: LocalizedStringResource, _ sign: String, value: Text? = nil, line: Bool = false) -> some View {
        row(title, sign, value: value, line: line) { EmptyView() }
    }

    private func row(_ title: LocalizedStringResource, _ sign: String, value: Text? = nil, line: Bool = false, go: (() -> Void)? = nil, @ViewBuilder picture: @escaping () -> some View) -> some View {
        ListRow(title: title, sign: sign, value: value, line: line, press: go ?? (model.household.isExample ? { noteCount += 1 } : nil), picture: picture)
    }

    private var broken: some View {
        Button { noteCount += 1 } label: {
            HStack(spacing: 14) {
                Image(systemName: "cpu").font(.system(size: 17)).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Model accounts").font(.fenir(.medium, 17)).foregroundStyle(Color.ink)
                    HStack(spacing: 7) {
                        Sign(activity: .needsYou, size: 14, tint: .broken)
                        Text("OpenRouter refused your key").font(.fenir(.text, 14))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(Color.broken)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(minHeight: 64)
            .background(Color.broken.opacity(0.16), in: .rect(cornerRadius: 14))
        }
        .buttonStyle(Press())
        .padding(.horizontal, -12)
        .padding(.top, 8).padding(.bottom, 4)
    }
}

private struct FoldBehavior: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        // Too short to fold all the way: it stays where the finger left it.
        guard context.contentSize.height - context.containerSize.height >= SettingsFold.travel else { return }
        target.rect.origin.y = SettingsFold.rest(for: target.rect.origin.y)
    }
}
