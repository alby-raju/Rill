import RillCore
import RillProviders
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
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = Capsule()
        let color = RillPalette.info
        Button(action: open) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(spectrum)
                    .scaleEffect(hovering && !reduceMotion ? 1.16 : 1)
                    .rotationEffect(.degrees(hovering && !reduceMotion ? 12 : 0))
                    .animation(RillMotion.selection(reduceMotion), value: hovering)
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
            .overlay {
                if hovering {
                    shape.strokeBorder(spectrum, lineWidth: 1.2)
                        .allowsHitTesting(false)
                }
            }
            .animation(RillMotion.transition(reduceMotion), value: hovering)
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
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
        Button(action: open) {
            HStack(spacing: 7) {
                Image(systemName: "flask.fill")
                    .font(.system(size: compact ? 12 : 14, weight: .medium))
                    .rotationEffect(.degrees(hovering && !reduceMotion ? -14 : 0))
                    .animation(RillMotion.selection(reduceMotion), value: hovering)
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
    @ObservedObject var chat: AgentChat

    var body: some View {
        GeometryReader { proxy in
            let large = store.agentChatExpanded
            let available = proxy.size
            let width = min(large ? 960 : 438, available.width - 44)
            let height =
                large ? min(820, available.height - 48) : min(660, available.height - 64)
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
                    .modifier(RillArrival(panel: true))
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
    @ViewState private var server = ""
    @FocusState private var composing: Bool

    init(chat: AgentChat) {
        self.chat = chat
        library = chat.library
    }

    private var welcome: Bool { chat.messages.isEmpty && !chat.locked && chat.pending == nil }
    private var canSend: Bool {
        chat.canInterpret && !chat.busy && !chat.attaching && !chat.empty && chat.disclosure == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let consent = chat.disclosure {
                ChatDisclosureView(
                    consent: consent, settings: settings, cancel: chat.cancelDisclosure,
                    confirm: { chat.confirmDisclosure(consent, in: store) })
            } else if browsing {
                ChatHistoryView(library: library, expanded: expanded)
            } else {
                VStack(spacing: 0) {
                    if welcome {
                        GeometryReader { viewport in
                            introduction(compact: !expanded && viewport.size.height < 416)
                        }
                    } else {
                        conversation
                    }
                    if !chat.busy {
                        if chat.plan == nil && (chat.locked || chat.pending != nil) {
                            HStack {
                                if chat.canAdvance {
                                    Button("Review next step") { chat.advance(in: store) }
                                    Text("\(chat.remainingSteps) left")
                                } else {
                                    Label("Awaiting your review", systemImage: "hand.raised")
                                }
                                Spacer()
                                Button("Cancel", action: chat.withdraw).buttonStyle(.link)
                            }.font(.caption.weight(.medium)).padding(.horizontal, inset + 6)
                                .padding(.bottom, 8)
                        }
                        composer
                            .disabled(chat.attaching)
                            .padding(.horizontal, inset)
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
            if chat.disclosure == nil && !browsing && dragging && !chat.locked {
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
            guard chat.disclosure == nil, !browsing, !chat.locked, !urls.isEmpty,
                urls.allSatisfy(\.isFileURL)
            else {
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
            composing = !chat.busy
        }
        .onChange(of: store.settingsSection) {
            if store.settingsSection == nil && !browsing && !chat.busy { composing = true }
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
        .onChange(of: chat.pending?.operation.turn.id) { _, _ in server = "" }
        .onChange(of: chat.disclosure?.id) {
            composing = chat.disclosure == nil && !chat.busy
        }
        .onDisappear { chat.cancelDisclosure() }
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
        .onChange(of: chat.busy) { _, locked in
            if !browsing && !locked && store.settingsSection == nil { composing = true }
        }
    }

    private func toggleHistory() {
        browsing.toggle()
        composing = !browsing && !chat.busy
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
                ChatAvatar(sender: .rill, size: 28).padding(.trailing, 3)
                Text("Ask Rill").font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button(action: openAgentSettings) {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape")
                        Text("AI settings")
                    }
                    .fixedSize().font(.callout.weight(.medium))
                    .foregroundStyle(RillPalette.accent)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(RillPalette.accent.opacity(0.10), in: Capsule())
                }
                .buttonStyle(RillInlineButtonStyle(radius: 15))
                .help("Choose a provider and review privacy settings in AI agents")
                .rillControlProbe("chat.settings")
                Button("Chat history", systemImage: "clock.arrow.circlepath", action: toggleHistory)
                    .help("Search saved chats in this workspace")
                    .rillControlProbe("chat.history")
                if !chat.empty || !chat.messages.isEmpty || chat.attachments.collection != nil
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
        .background(RillPalette.request)
    }

    private var currentCollection: RequestCollection? {
        guard store.selected == nil, chat.attachments.collection == nil,
            chat.attachments.environment == nil,
            let group = store.editor.collectionTab(store.selection, in: store.workspace),
            store.workspace.requests.contains(where: { $0.collectionID == group.id })
        else { return nil }
        return group
    }

    private var canEnable: Bool {
        settings.allowsEvaluation && !settings.evaluationEnabled && settings.configuredAdapter
    }

    private func introduction(compact: Bool) -> some View {
        ScrollView {
            VStack(spacing: expanded ? 22 : compact ? 9 : 15) {
                VStack(spacing: expanded ? 10 : compact ? 4 : 6) {
                    ChatIllustration()
                        .frame(height: expanded ? 144 : compact ? 60 : 76)
                    Text(
                        settings.isConfigured ? "What would you like to do?" : "Start with Ask Rill"
                    )
                    .font(.system(size: expanded ? 30 : 23, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                    Text(introductionDetail)
                        .font(.system(size: expanded ? 15 : 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 475)
                    if !settings.isConfigured {
                        if canEnable {
                            enableButton.padding(.top, 5)
                        } else {
                            Button(
                                "Open AI settings", systemImage: "gearshape",
                                action: openAgentSettings
                            )
                            .buttonStyle(RillButtonStyle()).padding(.top, 5)
                        }
                    }
                }
                .multilineTextAlignment(.center)
                prompts
            }
            .frame(maxWidth: 540)
            .padding(.horizontal, inset)
            .padding(.vertical, expanded ? 28 : compact ? 9 : 12)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }

    private var introductionDetail: String {
        if settings.isConfigured {
            return
                "Ask about a request, investigate a result or suggest a change. You review changes before they apply."
        }
        if canEnable {
            return settings.provider.external
                ? "Preview \(settings.provider.displayName) across all windows until you quit. You review changes and decide what to share each turn."
                : "Preview AI chat on this Mac across all windows until you quit. You review edits and requests first."
        }
        return
            "Choose a local tool or search offline Help. Check AI settings to see which models are available."
    }

    private func enablePreview() {
        settings.enableEvaluation()
        composing = true
    }

    private var enableButton: some View {
        Button(action: enablePreview) {
            Label(
                settings.provider == .device ? "Enable Apple Intelligence" : "Enable AI chat",
                systemImage: "sparkles")
        }
        .buttonStyle(RillButtonStyle(emphasis: .primary))
        .disabled(chat.locked || chat.pending != nil || chat.disclosure != nil)
        .help(
            "Enable the chat preview with \(settings.provider.displayName). Changes and requests require review."
        )
        .rillControlProbe("chat.enable")
    }

    private var prompts: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            Text("Local tools")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 5)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                if chat.attachments.collection != nil {
                    ChatStarter(
                        title: "Review file",
                        detail: "Choose an operation and inspect its destination.",
                        icon: "doc.text", color: RillPalette.accent
                    ) {
                        chat.reviewFile(in: store)
                    }
                } else if let group = currentCollection {
                    ChatStarter(
                        title: "Test collection",
                        detail: "Review each request and server before sending.",
                        icon: "checklist", color: RillPalette.accent
                    ) {
                        chat.reviewCollection(group.id, in: store)
                    }
                    .disabled(!chat.canReviewCollection)
                    .help("Review every request in this collection before approving the run.")
                    .rillControlProbe("chat.collection")
                } else if store.selected != nil {
                    ChatStarter(
                        title: "Explain request", detail: "Inspect the method, body and checks.",
                        icon: "text.alignleft", color: RillPalette.accent
                    ) {
                        chat.explainSelection(in: store)
                    }
                } else {
                    ChatStarter(
                        title: "Get started", detail: "Learn how to send your first request.",
                        icon: "book", color: RillPalette.accent
                    ) {
                        chat.showHelp("welcome")
                    }
                }
                Divider().padding(.leading, 55)
                ChatStarter(
                    title: "Recent results",
                    detail: "Check responses and failed tests from this chat.",
                    icon: "chart.bar.xaxis", color: Color(nsColor: RillSyntax.sky)
                ) {
                    chat.showRecent(in: store)
                }
                Divider().padding(.leading, 55)
                ChatStarter(
                    title: "Help", detail: "Browse the offline guide for this version of Rill.",
                    icon: "questionmark.circle", color: Color(nsColor: RillSyntax.violet)
                ) {
                    store.showHelp = true
                }
            }
            .padding(3)
            .background(RillPalette.response, in: shape)
            .overlay(RillOutline(shape: shape))
        }
    }

    private var footer: some View {
        VStack(spacing: 7) {
            if let issue = library.issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(RillPalette.destructive)
            }
            HStack(spacing: 6) {
                if settings.isConfigured {
                    Label(
                        settings.provider.displayName
                            + (settings.evaluationEnabled ? " · Preview" : ""),
                        systemImage: settings.provider.external ? "network" : "lock.shield"
                    )
                    .foregroundStyle(RillPalette.info)
                    .help(
                        settings.provider.external
                            ? "External processing requires your permission each turn."
                            : "Conversation runs on this Mac.")
                    if settings.provider.external {
                        Text("Ask each time").fontWeight(.medium)
                    }
                    if settings.evaluationEnabled {
                        Button("Turn off AI chat preview", systemImage: "power") {
                            settings.disableEvaluation()
                        }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                        .help("Turn off the preview and discard pending reviews")
                        .rillControlProbe("chat.disable")
                    }
                } else {
                    Label("Local tools · Inference off", systemImage: "lock.shield")
                    if canEnable && !welcome && !chat.locked && chat.pending == nil {
                        Button("Enable preview", action: enablePreview)
                            .buttonStyle(.link)
                            .help(
                                "Use \(settings.provider.displayName) across all windows until you quit. Review edits and requests first."
                            )
                            .disabled(chat.disclosure != nil)
                            .rillControlProbe("chat.enable")
                    }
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
            if settings.isConfigured, !settings.provider.external, let usage = chat.usage {
                DeviceTokenMeter(usage: usage)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Label(
                "AI can make mistakes. Check each action before approving.",
                systemImage: "exclamationmark.shield"
            )
            .font(.caption)
            .foregroundStyle(Color.primary.opacity(0.78))
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            .accessibilityLabel("AI can make mistakes. Check each action before approving.")
            .rillControlProbe("chat.caution")
        }.font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, inset + 3).padding(.vertical, 12)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 22) {
                    ForEach(chat.messages) { message in
                        AgentMessageView(message: message)
                            .modifier(RillArrival(enabled: message.id == chat.messages.last?.id))
                            .id(message.id)
                    }
                    if let file = chat.attachments.collection?.snapshot, chat.fileChoice != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Choose an operation").font(.headline)
                            Menu("Select from \(file.operations.count) operations") {
                                ForEach(file.operations.indices, id: \.self) { index in
                                    let draft = file.operations[index]
                                    Button(
                                        "\(index + 1) · \(draft.method.rawValue) \(RunConsole.label(draft.name))"
                                    ) {
                                        chat.chooseOperation(index, in: store)
                                    }
                                }
                            }
                        }.disabled(chat.busy)
                    }
                    if let pending = chat.pending {
                        HStack {
                            TextField("https://server.example", text: $server)
                                .accessibilityLabel("Local server address")
                            Button("Review") {
                                guard chat.pending?.id == pending.id else { return }
                                chat.setServer(server, in: store)
                                server = ""
                            }.disabled(server.isEmpty || chat.busy)
                        }
                        .onChange(of: pending.id) { server = "" }
                        .onDisappear { server = "" }
                    }
                    if chat.choice != nil || chat.plan != nil || chat.application != nil
                        || chat.review != nil
                    {
                        ChatTurnView(sender: .rill) {
                            reviewContent
                        }.id(chat.reviewID)
                    }
                    if chat.busy { progress }
                    Color.clear.frame(height: 1).id("bottom")
                }.padding(.horizontal, inset).padding(.vertical, 16)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(
                chat.messages.last?.guide == nil ? .bottom : .top, for: .initialOffset
            )
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .task(id: chat.scrollID) {
                // Let the progress row and the review exchange places before scrolling.
                await Task.yield()
                guard !Task.isCancelled else { return }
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

    @ViewBuilder
    private var reviewContent: some View {
        let reviewID = chat.reviewID
        if let choice = chat.choice {
            AgentRequestChoiceView(
                choice: choice, choose: { chat.choose($0, in: store) },
                canEditMessage: chat.hasEditablePrompt, edit: chat.edit
            ).id(choice.matches)
        }
        if let run = chat.plan {
            AgentReviewView(
                run: run, configuration: chat.configuration,
                collection: chat.reviewedCollection,
                hasEditablePrompt: chat.hasEditablePrompt,
                edit: chat.edit,
                approve: { chat.approve(store, reviewing: reviewID) }
            ).disabled(chat.busy)
        }
        if let action = chat.application {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: action.title).font(.headline)
                Text(verbatim: action.detail).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                ImpactPreview(change: action.impact) { ready in
                    HStack {
                        Spacer()
                        Button(
                            chat.hasEditablePrompt ? "Edit message" : "Cancel",
                            action: chat.edit
                        ).buttonStyle(
                            RillButtonStyle())
                        Button(action.button) {
                            chat.applyApplicationAction(store, reviewing: reviewID)
                        }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                        .disabled(!ready || chat.busy)
                        .rillControlProbe("chat.applyAction")
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RillPalette.canvas, in: RoundedRectangle(cornerRadius: 14))
        }
        if let review = chat.review {
            AgentEditReviewView(
                review: review, cancel: chat.declineEdit,
                apply: { chat.applyEdit(store, reviewing: reviewID) }
            ).disabled(chat.busy)
        }
    }

    private var progress: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                if chat.total == 0 {
                    ThinkingWave().frame(width: 32, height: 26)
                } else {
                    ChatAvatar(sender: .rill, size: 26)
                }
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
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 9) {
            if chat.attachments.collection != nil || chat.attachments.environment != nil {
                HStack(spacing: 8) {
                    if let file = chat.attachments.collection { chip(file.name, collection: true) }
                    if let file = chat.attachments.environment {
                        chip(file.name, collection: false)
                    }
                }
            } else if chat.pending == nil {
                composerContext
            }
            messageField
            Divider()
            sendControls
        }
        .padding(.horizontal, 13).padding(.top, 12).padding(.bottom, 9)
        .background(
            shape.fill(RillPalette.canvas).shadow(color: .black.opacity(0.08), radius: 9, y: 3)
        )
        .overlay(RillOutline(shape: shape))
        .overlay {
            if composing {
                shape.strokeBorder(spectrum, lineWidth: 1.4).allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var composerContext: some View {
        let focus = chat.focusedTarget(in: store)
        if let focus, focus.standalone, let origin = focus.address?.origin {
            contextLabel("GET", name: origin, color: methodColor(.GET))
                .help("The last address discussed in this chat.")
        } else if let focus, focus.isCollection {
            contextLabel("Collection", name: focus.title, color: RillPalette.accent)
        } else if let request = chat.focusedRequest(in: store) {
            contextLabel(
                request.method.rawValue,
                name: request.name.isEmpty ? "Untitled request" : RunConsole.label(request.name),
                color: methodColor(request.method)
            )
            .help(
                "The request in this conversation. Use the local tools menu to work with the selected tab."
            )
        } else if let group = currentCollection {
            contextLabel(
                "Collection", name: RunConsole.label(group.name), color: RillPalette.accent)
        }
    }

    private func contextLabel(_ badge: String, name: String, color: Color) -> some View {
        HStack(spacing: 7) {
            Text(verbatim: badge).font(.caption.monospaced().bold()).foregroundStyle(color)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(color.opacity(0.10), in: Capsule())
            Text(verbatim: name).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Context, " + badge + ", " + name)
    }

    private var messageField: some View {
        TextField(
            settings.isConfigured
                ? (chat.locked ? "Ask a follow-up or correct this review…" : "Ask about your work…")
                : "Search offline Help or draft a question…",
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
            Menu {
                if let request = store.selected {
                    Button("Review selected request") { chat.reviewRequest(request.id, in: store) }
                        .disabled(!chat.canReviewCollection)
                    Button("Explain selected request") { chat.explainSelection(in: store) }
                }
                if chat.attachments.collection != nil {
                    Button("Review attachment") { chat.reviewFile(in: store) }
                        .disabled(chat.locked || chat.pending != nil)
                }
                Button("Recent results") { chat.showRecent(in: store) }
                Button("Offline Help") { store.showHelp = true }
            } label: {
                Label("Local tools", systemImage: "ellipsis.circle")
                    .font(.callout.weight(.medium))
            }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Local tools")
            .help("Review a request or file, inspect results or open offline Help")
            Spacer(minLength: 0)
            if chat.attaching { ProgressView().controlSize(.small) }
            if expanded && canSend {
                Text("Return to send").font(.caption).foregroundStyle(.secondary)
            }
            if !chat.canInterpret {
                Button("Search Help", systemImage: "magnifyingglass") {
                    store.helpQuery = String(chat.prompt.prefix(256))
                    store.showHelp = true
                }
                .buttonStyle(RillButtonStyle(size: .compact))
                .disabled(chat.empty)
                .help("Search the bundled guide on this Mac. Keep this draft in Ask Rill.")
                .rillControlProbe("chat.searchHelp")
            } else {
                Button {
                    chat.submit(store)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .bold))
                        .offset(y: canSend && !reduceMotion ? -1 : 0)
                        .scaleEffect(canSend && !reduceMotion ? 1.05 : 0.92)
                        .foregroundStyle(
                            canSend ? (scheme == .dark ? Color.black : .white) : .secondary
                        )
                        .frame(width: 36, height: 36)
                        .background(
                            canSend ? RillPalette.accent : Color.primary.opacity(0.08), in: Circle()
                        )
                        .animation(RillMotion.selection(reduceMotion), value: canSend)
                }.buttonStyle(RillInlineButtonStyle(radius: 18))
                    .keyboardShortcut(
                        composing ? KeyboardShortcut(.return, modifiers: .command) : nil
                    )
                    .disabled(!canSend)
                    .accessibilityLabel("Send message").help("Send message (Return)")
                    .rillControlProbe("chat.send")
            }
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
                RillMotionCanvas(period: 5) { context, size, phase in
                    for band in 0..<16 {
                        let n = CGFloat(band) / 15
                        let scale = scale * (1 + 0.26 * sin(phase * 2 + n * 3))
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
