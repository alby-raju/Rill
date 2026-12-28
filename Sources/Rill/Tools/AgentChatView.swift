import RillCore
import SwiftUI

private let spectrum = LinearGradient(
    colors: [RillPalette.accent, .cyan, RillPalette.info, .purple],
    startPoint: .leading, endPoint: .trailing)

/// The main chat launcher keeps the wave’s spark mark.
struct AskRillButton: View {
    let open: () -> Void
    @ViewState private var hovering = false
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = Capsule()
        let color = RillPalette.info
        Button(action: open) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(spectrum)
                Text("Ask Rill")
                    .font(.system(size: 13, weight: .semibold))
            }
            .fixedSize()
            .foregroundStyle(scheme == .dark ? Color.primary : color)
            .padding(.horizontal, 15)
            .frame(height: 34)
            .background(color.opacity(hovering ? 0.23 : 0.13), in: shape)
            .overlay(
                shape.strokeBorder(
                    color.opacity(
                        contrast == .increased ? 0.95 : hovering ? 0.82 : 0.42))
            )
            .contentShape(shape)
        }
        .buttonStyle(RillInlineButtonStyle(radius: 18, showsGlass: false))
        .onHover { hovering = $0 }
        .help("Open the AI assistant (⇧⌘J)")
        .rillControlProbe("chat.launch")
    }
}

/// A test action belongs to the request. Its flask and mint surface distinguish it
/// from the global conversation launcher without suggesting an immediate send.
struct TestWithAIButton: View {
    var compact = false
    let open: () -> Void
    @ViewState private var hovering = false
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
        Button(action: open) {
            HStack(spacing: 7) {
                Image(systemName: "flask.fill")
                    .font(.system(size: compact ? 12 : 14, weight: .medium))
                Text("Test with AI")
                    .font(.system(size: compact ? 12 : 13, weight: .semibold))
            }
            .fixedSize()
            .foregroundStyle(RillPalette.accent)
            .padding(.horizontal, compact ? 10 : 13)
            .frame(height: compact ? 28 : 34)
            .background(RillPalette.accent.opacity(hovering ? 0.22 : 0.11), in: shape)
            .overlay(
                shape.strokeBorder(
                    RillPalette.accent.opacity(contrast == .increased ? 0.9 : hovering ? 0.62 : 0.3)
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(RillInlineButtonStyle(radius: compact ? 8 : 10, showsGlass: false))
        .onHover { hovering = $0 }
        .help("Prepare a test in Ask Rill. Review it before sending.")
        .rillControlProbe("chat.test")
    }
}

/// The workbench always owns the panel. An overlay can't allocate split-view space, detach
/// into another Space or restore the dimensions of a previously enlarged window.
struct AgentChatOverlay: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: AgentChat

    var body: some View {
        GeometryReader { proxy in
            let large = store.agentChatExpanded
            let available = proxy.size
            let width = min(large ? 960 : 438, available.width - 44)
            let height =
                large ? min(820, available.height - 48) : min(550, max(470, available.height - 200))
            let panel = RoundedRectangle(cornerRadius: 24, style: .continuous)
            ZStack(alignment: .topLeading) {
                if large {
                    Color.black.opacity(RillPalette.chatDimming).ignoresSafeArea()
                        .onTapGesture { store.agentChatExpanded = false }
                }
                AgentChatView(chat: chat)
                    .frame(width: width, height: height)
                    .clipShape(panel)
                    .overlay {
                        panel.strokeBorder(Color.primary.opacity(0.16)).allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.24), radius: 24, y: 10)
                    .shadow(color: .black.opacity(0.10), radius: 4, y: 1)
                    .position(
                        x: large ? available.width / 2 : available.width - width / 2 - 22,
                        y: large ? available.height / 2 : available.height - height / 2 - 22)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: large)
        }
    }
}

private struct ChatWindowAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct AgentChatView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var anchor = NSView()
    private var expanded: Bool { store.agentChatExpanded }
    private var inset: CGFloat { expanded ? 34 : 18 }
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var settings = AgentSettings.shared
    @ObservedObject var chat: AgentChat
    @ObservedObject private var library: ChatLibrary
    @ViewState private var browsing = false
    @ViewState private var dragging = false
    @FocusState private var composing: Bool

    init(chat: AgentChat) {
        self.chat = chat
        library = chat.library
    }

    private var welcome: Bool { chat.messages.isEmpty && !chat.busy }
    private var canSend: Bool { !chat.locked && !chat.empty }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if browsing {
                ChatHistoryView(library: library, expanded: expanded)
            } else {
                VStack(spacing: 0) {
                    if welcome {
                        Spacer(minLength: 8)
                        introduction
                        Spacer(minLength: 18)
                    } else {
                        conversation
                    }
                    if !chat.busy && chat.plan == nil && chat.review == nil
                        && chat.application == nil && chat.choice == nil
                    {
                        composer
                            .disabled(chat.attaching)
                            .padding(.horizontal, inset)
                        if welcome {
                            prompts.padding(.top, 18)
                                .opacity(chat.empty ? 1 : 0)
                                .disabled(!chat.empty)
                                .accessibilityHidden(!chat.empty)
                            Spacer(minLength: 8)
                        }
                    }
                    footer
                }
                .frame(maxWidth: 940, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ChatWindowAnchor(view: anchor).allowsHitTesting(false))
        .background {
            ZStack {
                RillPalette.chrome
                if welcome && !browsing {
                    RadialGradient(
                        colors: [RillPalette.accent.opacity(0.07), .clear],
                        center: UnitPoint(x: 0.5, y: 0.32), startRadius: 0, endRadius: 310)
                }
            }
        }
        .overlay {
            if !browsing && dragging && !chat.locked {
                RoundedRectangle(cornerRadius: 18)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18).strokeBorder(
                            spectrum, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    )
                    .overlay(
                        Label("Drop collection or environment JSON", systemImage: "paperclip").font(
                            .title3.bold())
                    )
                    .padding(16).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !browsing, !chat.locked, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else {
                return false
            }
            chat.attach(urls)
            return true
        } isTargeted: {
            dragging = $0
        }
        .task(id: store.agentChatLaunch) {
            // An explicit launch (including Test with AI) always shows the live
            // conversation. Dismissing Settings only restores keyboard focus.
            browsing = false
            await Task.yield()
            guard !Task.isCancelled, store.settingsSection == nil else { return }
            composing = !chat.locked
        }
        .onChange(of: store.settingsSection) {
            if store.settingsSection == nil && !browsing && !chat.locked { composing = true }
        }
        .onAppear {
            #if DEBUG
                if RillPreview.capturing { RillPreview.chatAnchor = anchor }
                if RillPreview.checkingAgentNavigation {
                    RillPreview.toggleChatScreen = toggleSize
                    RillPreview.showAgentSettings = openAgentSettings
                }
            #endif
        }
        .onExitCommand {
            guard store.settingsSection == nil else {
                store.closeSettings()
                return
            }
            if browsing {
                toggleHistory()
            } else if expanded {
                toggleSize()
            } else {
                store.closeAgentChat()
            }
        }
        .onChange(of: chat.locked) { _, locked in
            if !browsing && !locked && store.settingsSection == nil { composing = true }
        }
    }

    private func toggleHistory() {
        browsing.toggle()
        composing = !browsing && !chat.locked
    }

    private func toggleSize() {
        store.agentChatExpanded.toggle()
    }

    private func openAgentSettings() {
        composing = false
        store.settingsSection = .agents
    }

    private var header: some View {
        HStack(spacing: 5) {
            if browsing {
                Button("Back to chat", systemImage: "chevron.left", action: toggleHistory)
                    .help("Back to chat").rillControlProbe("chat.back")
                Text("Chat history").font(.system(size: 16, weight: .semibold))
                Spacer()
            } else {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(spectrum)
                    .padding(.trailing, 3)
                Text("Ask Rill").font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 4)
                Button(action: openAgentSettings) {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape")
                        Text(settings.isConfigured ? "AI settings" : "Set up AI")
                    }
                    .fixedSize().font(.callout.weight(.medium))
                    .foregroundStyle(RillPalette.accent)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(RillPalette.accent.opacity(0.10), in: Capsule())
                }
                .buttonStyle(RillInlineButtonStyle(radius: 15))
                .help("Configure IBM Bob or Apple Intelligence in Settings → AI agents")
                .rillControlProbe("chat.settings")
                Button("Chat history", systemImage: "clock.arrow.circlepath", action: toggleHistory)
                    .help("Search saved chats in this workspace")
                    .rillControlProbe("chat.history")
                if !chat.messages.isEmpty || chat.attachments.collection != nil
                    || chat.attachments.environment != nil
                {
                    Button("New chat", systemImage: "square.and.pencil") {
                        chat.reset()
                        composing = true
                    }
                    .help("Start fresh and remove attachments. Saved chats stay in History.")
                    .disabled(chat.busy || chat.attaching)
                    .rillControlProbe("chat.new")
                }
            }
            Button(
                expanded ? "Collapse chat" : "Expand chat",
                systemImage: expanded
                    ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                action: toggleSize
            )
            .help(expanded ? "Collapse chat" : "Expand chat")
            Button("Close chat", systemImage: "xmark") { store.closeAgentChat() }
                .help("Hide chat and keep this conversation")
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
        .labelStyle(.iconOnly)
        .padding(.leading, inset).padding(.trailing, inset - 6).frame(height: 56)
    }

    private var currentCollection: RequestCollection? {
        guard store.selected == nil, chat.attachments.collection == nil,
            chat.attachments.environment == nil,
            let group = store.editor.collectionTab(store.selection, in: store.workspace),
            store.workspace.requests.contains(where: { $0.collectionID == group.id })
        else { return nil }
        return group
    }

    private var introduction: some View {
        VStack(spacing: 9) {
            ChatIllustration()
                .frame(
                    minHeight: 0, idealHeight: expanded ? 190 : 118,
                    maxHeight: expanded ? 200 : 124)
            Text("What would you like to do?")
                .font(.system(size: expanded ? 32 : 23, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text(
                currentCollection == nil
                    ? "Ask how Rill works, create a workspace or run a test."
                    : "Review this collection or ask about a request by name."
            )
            .font(.system(size: expanded ? 15 : 13)).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).padding(.horizontal, inset)
    }

    private var prompts: some View {
        HStack(spacing: 10) {
            if chat.attachments.collection != nil {
                suggestion("play", "Run collection", prompt: "Run this attached collection")
            } else if let group = currentCollection {
                Button("Test collection", systemImage: "checklist") {
                    chat.reviewCollection(group.id, in: store)
                }
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .help("Review every request in this collection before approving the run.")
                .rillControlProbe("chat.collection")
            } else if store.selected != nil {
                suggestion(
                    "text.alignleft", "Explain request", prompt: "Walk me through this request.")
            } else {
                suggestion("link", "Test a URL", prompt: "GET ")
            }
            suggestion("book", "How to start", prompt: "How do I get started?")
        }
    }

    private func suggestion(_ icon: String, _ title: String, prompt: String? = nil) -> some View {
        Button {
            chat.prompt = prompt ?? title
            composing = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(RillPalette.info)
                Text(title).font(.callout.weight(.medium))
                Image(systemName: "arrow.up.left").font(.caption2.bold()).foregroundStyle(
                    .secondary)
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background(RillPalette.info.opacity(0.06), in: Capsule())
            .overlay(Capsule().stroke(RillPalette.line))
        }.buttonStyle(RillInlineButtonStyle(radius: 16))
    }

    private var footer: some View {
        VStack(spacing: 5) {
            if let issue = library.issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(RillPalette.destructive)
            }
            HStack(spacing: 6) {
                Image(systemName: settings.provider == .bob ? "network" : "lock.shield")
                    .foregroundStyle(settings.provider == .bob ? Color.orange : RillPalette.accent)
                if settings.provider == .bob {
                    Text("IBM Bob receives chat and API summaries. Omit secrets.")
                        .fixedSize(horizontal: false, vertical: true)
                } else if let usage = chat.usage {
                    Text("On this Mac")
                    Spacer(minLength: 0)
                    DeviceTokenMeter(usage: usage)
                } else {
                    Text("Apple Intelligence · On this Mac")
                }
                Spacer(minLength: 0)
                Button(action: toggleHistory) {
                    Label(
                        library.saving
                            ? (library.temporary ? "Session history" : "History on")
                            : "History paused",
                        systemImage: library.saving ? "clock" : "pause.circle"
                    )
                    .fixedSize()
                    .foregroundStyle(RillPalette.info)
                }.buttonStyle(.plain).help("Review chats or pause local history")
            }
        }.font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, inset).padding(.vertical, 14)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 17) {
                    ForEach(chat.messages) { message in
                        AgentMessageView(message: message).id(message.id)
                    }
                    if let unsent = chat.unsent, chat.empty {
                        HStack {
                            Button("Edit message") {
                                chat.prompt = unsent
                                composing = true
                            }
                            if settings.isConfigured {
                                Button("Retry") {
                                    chat.prompt = unsent
                                    chat.submit(store)
                                }.rillControlProbe("chat.retry")
                            } else {
                                Button("AI settings", action: openAgentSettings)
                            }
                        }.buttonStyle(RillButtonStyle(size: .compact))
                    }
                    if let choice = chat.choice {
                        AgentRequestChoiceView(
                            choice: choice, choose: { chat.choose($0, in: store) }, edit: chat.edit
                        ).id(choice.matches)
                    }
                    if let run = chat.plan {
                        AgentReviewView(
                            run: run, configuration: chat.configuration,
                            collection: chat.reviewedCollection,
                            hasEditablePrompt: chat.hasEditablePrompt,
                            edit: chat.edit,
                            approve: { chat.approve(store) })
                    }
                    if let action = chat.application {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: action.title).font(.headline)
                            Text(verbatim: action.detail).font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            HStack {
                                Spacer()
                                Button("Edit message", action: chat.edit).buttonStyle(
                                    RillButtonStyle())
                                Button(action.button) { chat.applyApplicationAction(store) }
                                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                                    .rillControlProbe("chat.applyAction")
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RillPalette.canvas, in: RoundedRectangle(cornerRadius: 14))
                    }
                    if let review = chat.review {
                        AgentEditReviewView(
                            review: review, cancel: chat.declineEdit,
                            apply: { chat.applyEdit(store) })
                    }
                    if chat.busy { progress }
                    Color.clear.frame(height: 1).id("bottom")
                }.padding(.horizontal, inset).padding(.vertical, 16)
            }
            .defaultScrollAnchor(
                chat.messages.last?.guide == nil ? .bottom : .top, for: .initialOffset
            )
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onChange(of: chat.scrollID, initial: true) { _, _ in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    if let last = chat.messages.last, last.guide != nil && !chat.locked {
                        proxy.scrollTo(last.id, anchor: .top)
                    } else {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }
        }
    }

    private var progress: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(spectrum)
                    .symbolEffect(.pulse, isActive: !reduceMotion)
                Text(chat.status).fontWeight(.medium).lineLimit(2)
                Spacer()
                if chat.total > 0 {
                    Text("\(chat.completed) of \(chat.total)").monospacedDigit()
                }
                Button("Stop", systemImage: "stop.fill", role: .destructive) { chat.stop() }
                    .buttonStyle(RillButtonStyle(size: .compact))
            }
            if chat.total > 0 {
                ProgressView(value: Double(chat.completed), total: Double(chat.total))
                    .tint(RillPalette.accent)
            }
        }.padding(16).background(
            RillPalette.info.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
    }

    private var composer: some View {
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            if chat.attachments.collection != nil || chat.attachments.environment != nil {
                HStack(spacing: 8) {
                    if let file = chat.attachments.collection { chip(file.name, collection: true) }
                    if let file = chat.attachments.environment {
                        chip(file.name, collection: false)
                    }
                }
            }
            messageField
            sendControls
        }
        .padding(15)
        .background(
            shape.fill(RillPalette.canvas).shadow(color: .black.opacity(0.08), radius: 15, y: 6)
        )
        .overlay(shape.strokeBorder(spectrum.opacity(composing ? 0.78 : 0.4), lineWidth: 1.2))
        .background(
            shape.stroke(spectrum.opacity(composing ? 0.18 : 0.07), lineWidth: 3).blur(radius: 9))
    }

    private var messageField: some View {
        TextField(
            chat.pending == nil ? "Ask Rill or paste a URL…" : "Paste the server address…",
            text: $chat.prompt, axis: .vertical
        )
        .textFieldStyle(.plain).font(.system(size: expanded ? 16 : 14)).lineLimit(2...4)
        .accessibilityLabel("Message Ask Rill")
        .focused($composing).padding(.horizontal, 5)
        .onKeyPress(keys: [.return], phases: .down) { key in
            guard !key.modifiers.contains(.shift) else { return .ignored }
            if canSend { chat.submit(store) }
            return .handled
        }
        .onSubmit { if canSend { chat.submit(store) } }
    }

    private var sendControls: some View {
        HStack(spacing: 10) {
            Button {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = true
                panel.allowedContentTypes = [.json]
                panel.prompt = "Attach"
                panel.message =
                    "Choose a collection or workspace and an optional Postman environment."
                guard let owner = anchor.window else { return }
                panel.beginSheetModal(for: owner) { response in
                    if response == .OK { chat.attach(panel.urls) }
                }
            } label: {
                Label("Attach JSON", systemImage: "paperclip")
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
            .help("Attach a collection or Postman environment")
            if let focus = chat.focusedTarget(in: store), focus.standalone,
                let origin = focus.address?.origin, chat.pending == nil
            {
                Text("GET · " + origin).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help("The last URL in this chat. Mention the open request to switch back.")
            } else if let focus = chat.focusedTarget(in: store), focus.isCollection,
                chat.pending == nil
            {
                Label(focus.title, systemImage: "folder")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else if let request = chat.focusedRequest(in: store),
                chat.attachments.collection == nil,
                chat.pending == nil
            {
                Divider().frame(height: 14)
                Text(
                    "\(request.method.rawValue) · \(request.name.isEmpty ? "Untitled request" : request.name)"
                )
                .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                .help(
                    "The request in this conversation. Ask for another by name or say “current request” to use the open tab."
                )
            }
            Spacer()
            if chat.attaching { ProgressView().controlSize(.small) }
            if expanded && canSend {
                Text("Return to send").font(.caption).foregroundStyle(.secondary)
            }
            Button {
                chat.submit(store)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(
                        canSend ? (scheme == .dark ? Color.black : .white) : .secondary
                    )
                    .frame(width: 36, height: 36)
                    .background(
                        canSend ? RillPalette.accent : Color.primary.opacity(0.08), in: Circle())
            }.buttonStyle(RillInlineButtonStyle(radius: 18))
                .keyboardShortcut(composing ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .disabled(!canSend)
                .accessibilityLabel("Send message").help("Send message (Return)")
                .rillControlProbe("chat.send")
        }
    }

    private func chip(_ name: String, collection: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: collection ? "doc.text" : "square.stack.3d.up")
                .foregroundStyle(RillPalette.accent)
            Text(name).lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
            Button("Remove \(name)", systemImage: "xmark") {
                chat.removeAttachment(collection: collection)
            }.labelStyle(.iconOnly).buttonStyle(
                RillButtonStyle(emphasis: .quiet, size: .compactIcon))
        }.padding(.leading, 10).padding(.trailing, 3).padding(.vertical, 2)
            .background(RillPalette.accent.opacity(0.09), in: Capsule())
            .help(collection ? "Collection · \(name)" : "Environment · \(name)")
    }
}

struct AgentWave: View {
    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.height / 120, geometry.size.width / 300)
            ZStack {
                Canvas { context, size in
                    for band in 0..<16 {
                        let n = CGFloat(band) / 15
                        let y = size.height * 0.5
                        let w = size.width
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addCurve(
                            to: CGPoint(x: w * 0.5, y: y),
                            control1: CGPoint(x: w * 0.23, y: y + 92 * scale * (n - 0.5)),
                            control2: CGPoint(x: w * 0.32, y: y - 106 * scale * n))
                        path.addCurve(
                            to: CGPoint(x: w, y: y),
                            control1: CGPoint(x: w * 0.68, y: y + 106 * scale * n),
                            control2: CGPoint(x: w * 0.77, y: y - 92 * scale * (n - 0.5)))
                        context.stroke(
                            path,
                            with: .linearGradient(
                                Gradient(colors: [.clear, .mint, .cyan, .purple, .clear]),
                                startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 0.8)
                    }
                }
                Image(systemName: "sparkles").font(.system(size: 30 * scale, weight: .medium))
                    .foregroundStyle(spectrum)
                    .frame(width: 68 * scale, height: 68 * scale)
                    .background(RillPalette.canvas, in: Circle())
                    .overlay(Circle().stroke(spectrum.opacity(0.65)))
                    .shadow(color: .cyan.opacity(0.32), radius: 20)
            }
        }.accessibilityHidden(true)

    }
}
