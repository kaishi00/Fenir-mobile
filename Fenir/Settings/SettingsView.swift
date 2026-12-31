import SwiftUI

/// The first page of Settings: the person in a place of their own, then an open list.
/// Its header is built. The pages behind the rows come with the server, so for now they say so.
struct SettingsView: View {
    let model: AppModel
    let close: () -> Void
    @State private var scrolled: CGFloat = 0
    @State private var note = false
    @State private var noteCount = 0
    @State private var triesAway = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: model.safeTop + 160 + 12)
                row("About you", "person")
                row("Devices & password", "iphone", value: "3", line: true)
                section("Preferences")
                row("Notifications", "bell", value: "On")
                row("Appearance", "circle.lefthalf.filled", value: "Automatic", line: true) {
                    HStack(spacing: -5) {
                        Cut().fill(Color(uiColor: Look.iris)).frame(width: 16, height: 16).offset(y: -2)
                        Cut().fill(Color(uiColor: Look.ice)).frame(width: 16, height: 16).offset(y: 3)
                    }
                }
                row("Default send action", "arrow.up", value: "Steer", line: true)
                section("AI & usage")
                broken
                row("Web search", "globe", value: "Parallel")
                row("Token usage", "chart.bar", value: "1.0M", line: true) {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(Array([12, 15, 9, 14, 17, 13, 10].enumerated()), id: \.offset) { at, height in
                            RoundedRectangle(cornerRadius: 1).fill(at == 6 ? Color.ink : .quiet.opacity(0.55)).frame(width: 3, height: CGFloat(height))
                        }
                    }
                }
                section("Household & connection")
                row("People", "person.2", value: "2")
                row("Remote access", "point.topleft.down.to.point.bottomright.curvepath", value: "Automatic", line: true, go: { triesAway = true }) { EmptyView() }
                Color.clear.frame(height: 80)
            }
            .padding(.horizontal, 24)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(FoldBehavior())
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in scrolled = y }
        .overlay(alignment: .top) { header(SettingsFold(scrolled: scrolled, top: model.safeTop, width: model.width)) }
        .overlay(alignment: .bottom) {
            if note {
                Text("The pages behind this aren’t in this test")
                    .font(.fenir(.medium, 15)).foregroundStyle(Color.ink)
                    .padding(.horizontal, 17).padding(.vertical, 11)
                    .background(Color.raisedMore, in: .rect(cornerRadius: 14))
                    .padding(.bottom, 40)
                    .transition(.opacity.combined(with: .offset(y: 12)))
            }
        }
        .background(Color.page)
        .task(id: noteCount) {
            guard noteCount > 0 else { return }
            Motion.with(Motion.quick) { note = true }
            AccessibilityNotification.Announcement("The pages behind this aren’t in this test").post()
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { Motion.with(Motion.quick) { note = false } }
        }
        .accessibilityAction(.escape, close)
        .sheet(isPresented: $triesAway) { AwayTrialView() }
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
            Text("Settings").font(.fenir(.strong, 17)).foregroundStyle(Color.ink)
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
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .medium)).foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(Press())
            .accessibilityLabel("Back")
            .accessibilityIdentifier("settings-back")
            .padding(.leading, 8)
            .padding(.top, fold.top)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.fenir(.display, 20)).tracking(-0.2).foregroundStyle(Color.ink)
            .padding(.top, 26).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ title: String, _ sign: String, value: String? = nil, line: Bool = false) -> some View {
        row(title, sign, value: value, line: line) { EmptyView() }
    }

    private func row(_ title: String, _ sign: String, value: String? = nil, line: Bool = false, go: (() -> Void)? = nil, @ViewBuilder picture: () -> some View) -> some View {
        Button { if let go { go() } else { noteCount += 1 } } label: {
            HStack(spacing: 14) {
                Image(systemName: sign).font(.system(size: 17)).foregroundStyle(Color.quiet).frame(width: 22)
                Text(title).font(.fenir(.text, 17)).foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                HStack(spacing: 10) {
                    picture()
                    if let value { Text(value).font(.fenir(.text, 15)).foregroundStyle(Color.quiet) }
                }
                chevron(.quiet)
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(Press())
        .overlay(alignment: .top) {
            if line { Rectangle().fill(Color.edge.opacity(0.34)).frame(height: 1).padding(.leading, 36) }
        }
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
                chevron(.broken)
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

    private func chevron(_ color: Color) -> some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(color)
    }
}

private struct FoldBehavior: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        // Too short to fold all the way: it stays where the finger left it.
        guard context.contentSize.height - context.containerSize.height >= SettingsFold.travel else { return }
        target.rect.origin.y = SettingsFold.rest(for: target.rect.origin.y)
    }
}
