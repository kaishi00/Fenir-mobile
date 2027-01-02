import SwiftUI

/// The one thing at the bottom, and what opens out of it.
struct DockLayer: View {
    let model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            // What scrolls by fades out under the bar.
            LinearGradient(colors: [Color.page.opacity(0), .page.opacity(0.9), .page], startPoint: .top, endPoint: .bottom)
                .frame(height: model.dockHeight + 26 + 60)
                .offset(y: 60)
                .allowsHitTesting(false)
            Dock(model: model)
            if let dictation = model.dictation, let conversation = model.conversation(dictation.conversation) {
                DictationPanel(model: model, dictation: dictation, bot: conversation.bot)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.panelHeight = $0 }
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.combined(with: .offset(y: 14)).combined(with: .scale(scale: 0.97, anchor: .bottom))))
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

/// The bots' faces at Home, the message box in a chat. The face of the bot you go to travels from one into the other.
struct Dock: View {
    let model: AppModel
    @FocusState private var writes: Bool

    /// Where things stand in the bar, so that every face can go from one place to another by itself.
    struct Places {
        let width: CGFloat, height: CGFloat, count: Int
        static let face: CGFloat = 42, small: CGFloat = 34

        func slot(_ at: Int) -> CGPoint {
            let each = (width - 14) / CGFloat(max(1, count))
            return CGPoint(x: 7 + each * (CGFloat(at) + 0.5), y: AppModel.rowHeight / 2)
        }
        var slotWidth: CGFloat { (width - 14) / CGFloat(max(1, count)) }
        var inBox: CGPoint { CGPoint(x: 6 + 23, y: height - 6 - 22) }
    }

    private var inChat: Bool { model.current != nil }
    /// Hiding is said for each part, because a `false` further out would show VoiceOver what is hidden inside.
    private var isTalking: Bool { model.dictation != nil }
    private var showsFaces: Bool { !inChat || model.choosing }
    private var bots: [Conversation] { model.conversations }

    var body: some View {
        let places = Places(width: model.width - 24, height: model.dockHeight, count: bots.count + (model.choosing ? 1 : 0))
        ZStack(alignment: .topLeading) {
            chosenPlace(places)
            home(places)
            Composer(model: model, writes: $writes)
                .frame(width: places.width, height: model.composerHeight, alignment: .bottom)
                .offset(x: inChat ? 0 : 14, y: places.height - model.composerHeight)
                .opacity(inChat ? 1 : 0)
                .allowsHitTesting(inChat)
                .accessibilityHidden(!inChat || isTalking)
            ForEach(Array(bots.enumerated()), id: \.element.id) { at, conversation in
                face(conversation, at: at, places)
            }
        }
        .frame(width: places.width, height: places.height, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 27)
                .fill(.ultraThinMaterial)
                .overlay { RoundedRectangle(cornerRadius: 27).fill(Color(uiColor: Look.glass).opacity(0.72)) }
        }
        .clipShape(.rect(cornerRadius: 27))
        .overlay { RoundedRectangle(cornerRadius: 27).strokeBorder(Color.ink.opacity(0.09), lineWidth: 1) }
        .overlay { if inChat, model.openConversation?.isAnswering == true { RunningLight().transition(.opacity) } }
        .shadow(color: .black.opacity(0.3), radius: 17, y: 10)
        .animation(Motion.normal, value: model.openConversation?.isAnswering)
        .onChange(of: model.writeRequests) { writes = true }
        .onChange(of: writes) { _, now in
            model.isWriting = now
            if now { Motion.with(Motion.panel) { model.choosing = false } }
        }
        .onChange(of: model.current) { _, now in if now == nil { writes = false } }
    }

    private func face(_ conversation: Conversation, at: Int, _ places: Places) -> some View {
        let isOpen = model.currentBot == conversation.id
        let place = showsFaces ? places.slot(at + (model.choosing ? 1 : 0)) : isOpen ? places.inBox : CGPoint(x: places.slot(at).x, y: places.inBox.y)
        return Button { model.open(conversation.id) } label: {
            Avatar(bot: conversation.bot, size: Places.face, activity: conversation.activity, awake: isOpen, moves: showsFaces && model.current != nil /* at Home the larger ones do */)
                .overlay(alignment: conversation.activity == .hasNews ? .topTrailing : .bottomTrailing) {
                    if showsFaces { badge(conversation.activity).offset(x: 6, y: conversation.activity == .hasNews ? -4 : 5).transition(.scale.combined(with: .opacity)) }
                }
                .frame(width: showsFaces ? places.slotWidth : 46, height: 58)
                .contentShape(.rect)
        }
        .buttonStyle(Press())
        .gesture(Hold(talkTo: conversation.id, model: model))
        .accessibilityLabel(conversation.bot.name)
        .accessibilityValue(conversation.activity.words(role: conversation.bot.role))
        .accessibilityHint("Opens the chat")
        .accessibilityActions { if model.canListen { Button("Talk to \(conversation.bot.name)") { model.talk(to: conversation.id) } } }
        .accessibilityHidden(!showsFaces || isTalking)
        .accessibilityIdentifier("face-\(conversation.bot.name)")
        .scaleEffect(showsFaces ? 1 : isOpen ? Places.small / Places.face : 0.6)
        .opacity(showsFaces || isOpen ? 1 : 0)
        .position(place)
        // In the message box the face is a button of its own, which opens the bar.
        .allowsHitTesting(showsFaces)
    }

    private func badge(_ activity: Activity) -> some View {
        Sign(activity: activity, size: 15)
            .padding(activity == .rests ? 0 : 2)
            .background(activity == .rests ? Color.clear : .raised, in: .circle)
    }

    private func home(_ places: Places) -> some View {
        Button { model.open(nil) } label: {
            Image(systemName: "house").font(.system(size: 21)).foregroundStyle(Color.ink)
                .frame(width: places.slotWidth, height: 58).contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityLabel(Text(.home))
        .position(places.slot(0))
        .opacity(model.choosing ? 1 : 0)
        .scaleEffect(model.choosing ? 1 : 0.8)
        .allowsHitTesting(model.choosing)
        .accessibilityHidden(!model.choosing || isTalking)
    }

    private func chosenPlace(_ places: Places) -> some View {
        let open = model.current ?? model.lastOpen, at = bots.firstIndex { $0.id == (model.under(open) ?? open) } ?? 0
        return RoundedRectangle(cornerRadius: 20).fill(Color.raisedMore)
            .frame(width: places.slotWidth, height: 58)
            .position(places.slot(at + 1))
            .opacity(model.choosing ? 1 : 0)
    }
}

/// The message box: the bot's face, the words, the microphone, and Send or Stop.
struct Composer: View {
    let model: AppModel
    var writes: FocusState<Bool>.Binding

    private var conversation: Conversation? { (model.current ?? model.lastOpen).flatMap(model.conversation) }

    private var writesOut: Bool { conversation.map { model.household.writesOut.contains($0.id) } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            if hasAttached { AttachedRow(model: model).transition(.opacity) }
            row
        }
        .onChange(of: hasAttached, initial: true) { _, now in Motion.with(Motion.quick) { model.attachedHeight = now ? AppModel.attachedRow : 0 } }
    }

    private var hasAttached: Bool { !model.attached.isEmpty || model.takesIn > 0 }

    private var row: some View {
        let name = conversation?.bot.name ?? ""
        return HStack(alignment: .bottom, spacing: 0) {
            // The face itself is drawn by the bar, because it travels.
            Button { Motion.with(Motion.panel) { model.toggleChoosing() } } label: {
                ZStack(alignment: .bottomTrailing) {
                    if model.choosing, let conversation {
                        Avatar(bot: conversation.bot, size: Dock.Places.small, activity: conversation.activity, awake: true)
                            .transition(.identity)
                    } else {
                        Color.clear.frame(width: Dock.Places.small, height: Dock.Places.small)
                    }
                }
                .frame(width: 46, height: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .gesture(Hold(talkTo: conversation?.id ?? "", model: model))
            .accessibilityLabel(model.choosing ? Text("\(name). Hide all bots") : Text("\(name). Show all bots"))
            .accessibilityIdentifier("message-face")

            TextField("", text: Binding { model.draft } set: { model.write($0) }, prompt: (writesOut ? Text("Writing out what you said") : Text("Message \(name)")).foregroundStyle(Color.quiet), axis: .vertical)
                .font(.fenir(.text, 17))
                .foregroundStyle(Color.ink)
                .tint(.turn)
                .lineLimit(1...5)
                .focused(writes)
                .padding(.horizontal, 6)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                // As tall as its words. The bar follows it, not the other way round. It stands out here
                // because a frame with only a least height takes what the bar offers, not what the words need.
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    Motion.with(Motion.quick) { model.fieldHeight = height }
                }
                .contentShape(.rect)
                .onTapGesture { writes.wrappedValue = true }
                .accessibilityLabel("Message \(name)")
                .accessibilityIdentifier("message-box")

            if !model.household.isExample {
                Menu {
                    Button { model.pick(.photos) } label: { Label(.photos, systemImage: "photo.on.rectangle") }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { model.pick(.camera) } label: { Label("Take a photo", systemImage: "camera") } }
                    Button { model.pick(.files) } label: { Label(.filesApp, systemImage: "folder") }
                } label: {
                    Image(systemName: "plus").font(.system(size: 20)).foregroundStyle(Color.ink).frame(width: 40, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Add something")
                .accessibilityIdentifier("add")
            }

            if model.canListen {
                Button { if let conversation { Motion.with(Motion.panel) { model.talk(to: conversation.id) } } } label: {
                    Image(systemName: "mic").font(.system(size: 20)).foregroundStyle(Color.ink).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(Press())
                .gesture(Hold(talkTo: conversation?.id ?? "", model: model))
                .accessibilityLabel("Say it")
                .accessibilityIdentifier("microphone")
            }

            if model.canSend {
                let color = conversation?.bot.color.color ?? .turn, words = conversation?.bot.color.words ?? .page
                if let ways = conversation?.ways, !ways.isEmpty {
                    // Held, it shows the other ways.
                    let usual = ways.contains(model.household.usualWay) ? model.household.usualWay : .steer
                    Menu {
                        ForEach(ways.filter { $0 != usual }, id: \.self) { way in
                            Button { model.send(way) } label: { Text(way.name); Text(way.does) }
                        }
                    } label: { face("arrow.up", color, words) } primaryAction: { model.send() }
                        .accessibilityLabel(Text(.send))
                        .accessibilityValue(Text(usual.name))
                        .accessibilityHint(Text(usual.does))
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                } else { action("arrow.up", .send, color, words) { model.send() } }
            } else if conversation?.isAnswering == true {
                action("stop.fill", "Stop the answer", Color(uiColor: Look.ice), Color(uiColor: Look.dark)) { conversation?.stop() }
            }
        }
        .padding(6)
        .animation(Motion.bounce, value: model.canSend)
        .animation(Motion.bounce, value: conversation?.isAnswering)
    }

    private func face(_ sign: String, _ color: Color, _ words: Color) -> some View {
        Image(systemName: sign)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(words)
            .frame(width: 44, height: 44)
            .background(color, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 6, bottomTrailingRadius: 18, topTrailingRadius: 6))
    }

    private func action(_ sign: String, _ label: LocalizedStringResource, _ color: Color, _ words: Color, press: @escaping () -> Void) -> some View {
        Button(action: press) { face(sign, color, words) }
        .buttonStyle(Press())
        .accessibilityLabel(Text(label))
        .transition(.scale(scale: 0.5).combined(with: .opacity))
    }
}

/// Light that runs along the edge of the message box while the bot is at it.
struct RunningLight: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var turned = false

    var body: some View {
        GeometryReader { space in
            let side = hypot(space.size.width, space.size.height)
            AngularGradient(stops: [.init(color: .clear, location: 0.55), .init(color: Color(uiColor: Look.ice), location: 0.8), .init(color: .clear, location: 0.95)], center: .center)
                .frame(width: side, height: side)
                .rotationEffect(.degrees(turned ? 360 : 0))
                .position(x: space.size.width / 2, y: space.size.height / 2)
        }
        .mask { RoundedRectangle(cornerRadius: 27).strokeBorder(lineWidth: 1.5) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !calm else { return }
            withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) { turned = true }
        }
    }
}
