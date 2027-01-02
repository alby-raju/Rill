import SwiftUI

struct LaunchView: View {
    let status: String
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "water.waves")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(RillSpectrum.gradient)
                .background { RillWaveform().frame(width: 232, height: 60) }
            Text("Rill").font(.system(size: 32, weight: .bold, design: .rounded))
            HStack(spacing: 8) {
                if !reduceMotion { ProgressView().controlSize(.small) }
                Text(status).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(RillPalette.request)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Opening Rill").accessibilityValue(status)
    }
}

struct WelcomeView: View {
    @EnvironmentObject private var store: WorkbenchStore
    private var fresh: Bool { store.workspace.requests.isEmpty }

    var body: some View {
        GeometryReader { viewport in
            let compact = viewport.size.height < 680 || viewport.size.width < 800
            RillScrollView {
                VStack(alignment: .leading, spacing: compact ? 18 : 28) {
                    welcome(compact: compact)
                    actions
                    tools
                }
                .frame(maxWidth: 860, alignment: .leading)
                .padding(.horizontal, compact ? 24 : 48)
                .padding(.vertical, compact ? 16 : 28)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
        }
        .background(RillPalette.request)
    }

    private func welcome(compact: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                Text(fresh ? "Welcome to Rill" : "Welcome back")
                    .font(.system(size: compact ? 36 : 46, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text(
                    fresh
                        ? "Start with an API spec or app URL below. Curious how a test works? Try a local request."
                        : "Pick up a saved request or start testing a new API."
                )
                .font(.system(size: compact ? 15 : 17)).lineSpacing(3)
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: compact ? 304 : 370, alignment: .leading)
                if fresh {
                    sampleAction.padding(.top, 8)
                } else {
                    Button("Open Library", systemImage: "books.vertical") {
                        store.openSpaceTab()
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .primary, size: .send))
                    .disabled(!store.canEdit)
                    .rillControlProbe("welcome.library")
                    .padding(.top, 8)
                }
                Text(fresh ? "Saves a request and a local mock in this workspace." : librarySummary)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            WelcomeIllustration()
                .aspectRatio(1.52, contentMode: .fit)
                .frame(maxWidth: compact ? 264 : 340)
        }
    }

    private var librarySummary: String {
        let requests = store.workspace.requests.count
        let collections = store.workspace.collections.count
        let saved = requests == 1 ? "1 saved request" : "\(requests) saved requests"
        guard collections > 0 else { return saved }
        return saved + (collections == 1 ? " · 1 collection" : " · \(collections) collections")
    }

    private var sampleAction: some View {
        Button(
            store.startingWelcomeDemo ? "Starting sample…" : "Send sample request",
            systemImage: "paperplane.fill"
        ) {
            store.runWelcomeDemo()
        }
        .buttonStyle(
            RillButtonStyle(
                emphasis: fresh ? .primary : .quiet, size: fresh ? .send : .compact)
        )
        .disabled(!store.canRunWelcomeDemo)
        .help(
            "Start a sample API on this Mac and send GET /health. Rill saves both in your workspace."
        )
        .accessibilityHint(
            "Starts a local API, sends a GET request and shows the JSON reply in Body."
        )
        .rillControlProbe("welcome.send")
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                card(
                    featured: true,
                    "Test an API spec", detail: "OpenAPI or Swagger",
                    tint: RillPalette.accent
                ) {
                    SpecIllustration().frame(width: 52, height: 30)
                } action: {
                    store.showAPITools = true
                }
                .disabled(!store.canEdit)
                .rillControlProbe("welcome.spec")
                card(
                    featured: true,
                    "Ask Rill", detail: "Draft or explain a request",
                    tint: Color(nsColor: RillSyntax.violet)
                ) {
                    RillWaveform().frame(maxWidth: 108).frame(height: 28)
                } action: {
                    store.openAgentHome()
                }
                .help("Open Ask Rill (⇧⌘J)")
                .rillControlProbe("welcome.ask")
            }.fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                card("New request", detail: "Blank or template", tint: RillPalette.accent) {
                    Image(systemName: "plus")
                } action: {
                    store.chooseNewRequest()
                }
                .disabled(!store.canEdit)
                .rillControlProbe("welcome.new")
                card(
                    "Import request", detail: "cURL or HTTPie", tint: Color(nsColor: RillSyntax.sky)
                ) {
                    Image(systemName: "square.and.arrow.down")
                } action: {
                    store.showCommandImport = true
                }
                .rillControlProbe("welcome.import")
                card(
                    "AI assistants", detail: "Providers and apps",
                    tint: Color(nsColor: RillSyntax.violet)
                ) {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                } action: {
                    store.showMCPSetup = true
                }
                .help("Choose an AI provider or test APIs from another app")
                .rillControlProbe("welcome.mcp")
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 14) {
                Button("Explore the guide", systemImage: "book") { store.showHelp = true }
                RillGuideButton(.home)
                if fresh {
                    Button("Library", systemImage: "books.vertical") { store.openSpaceTab() }
                } else {
                    Button("Environments", systemImage: "square.stack.3d.up") {
                        store.showEnvironments = true
                    }
                    Spacer(minLength: 0)
                    sampleAction
                }
            }
            .font(.callout.weight(.semibold)).foregroundStyle(RillPalette.accent)
            .buttonStyle(RillInlineButtonStyle())
        }
    }

    private func card<Art: View>(
        featured: Bool = false,
        _ title: String, detail: String, tint: Color,
        @ViewBuilder art: () -> Art, action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    art().font(.system(size: 21, weight: .medium)).foregroundStyle(tint)
                        .accessibilityHidden(true)
                    Spacer(minLength: 4)
                    if featured {
                        Image(systemName: "arrow.up.right").font(.headline).foregroundStyle(tint)
                            .frame(width: 24, height: 24).background(
                                tint.opacity(0.11), in: Circle())
                    }
                }.frame(height: 28)
                Text(title).font(.system(size: 17, weight: .bold, design: .rounded))
                Text(detail).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                LinearGradient(
                    colors: featured
                        ? [tint.opacity(0.13), tint.opacity(0.02)] : [.clear, .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing), in: shape
            )
            .background(RillPalette.response, in: shape)
            .overlay { shape.strokeBorder(featured ? tint.opacity(0.24) : RillPalette.line) }
            .contentShape(shape)
        }
        .buttonStyle(ShortcutStyle(tint: tint))
        .accessibilityLabel(title).accessibilityValue(detail)
        .rillExplain(title)
    }
}

private struct ShortcutStyle: ButtonStyle {
    let tint: Color
    @ViewState private var hovering = false
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let engaged = enabled && hovering
        let moves = RillMotion.enabled(reduceMotion)
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(tint.opacity(engaged ? 0.65 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
            .shadow(color: tint.opacity(engaged ? 0.22 : 0), radius: 11, y: 5)
            .scaleEffect(moves && configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.5)
            .animation(RillMotion.transition(reduceMotion), value: hovering)
            .animation(
                RillMotion.press(configuration.isPressed, reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
            .onHover { hovering = $0 }
    }
}
