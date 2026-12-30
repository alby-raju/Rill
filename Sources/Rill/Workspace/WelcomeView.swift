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
                VStack(alignment: .leading, spacing: compact ? 24 : 34) {
                    welcome(compact: compact)
                    actions
                    tools
                }
                .frame(maxWidth: 860, alignment: .leading)
                .padding(.horizontal, compact ? 36 : 64)
                .padding(.vertical, compact ? 24 : 32)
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
                        ? "Try a sample API on your Mac, then ask Rill to explain the response."
                        : "Ask Rill to plan a test, debug a response or help you edit a request."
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
                .frame(maxWidth: compact ? 310 : 400)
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
            HStack {
                Text(fresh ? "Start with your own API" : "Quick actions")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                RillGuideButton(.home)
                if !fresh {
                    Spacer()
                    sampleAction
                }
            }
            HStack(spacing: 12) {
                shortcut(
                    "New request", detail: "Start blank or use a template", icon: "plus",
                    tint: RillPalette.accent
                ) {
                    store.chooseNewRequest()
                }.disabled(!store.canEdit)
                shortcut(
                    "Import request", detail: "Paste cURL or HTTPie", icon: "square.and.arrow.down",
                    tint: Color(nsColor: RillSyntax.sky)
                ) {
                    store.showCommandImport = true
                }
                shortcut(
                    "Ask Rill",
                    detail: fresh ? "Explore your API with AI" : "Plan an API test with AI",
                    icon: "sparkles", tint: .gray, highlight: true
                ) {
                    store.openAgentHome()
                }
                .help("Open Ask Rill (⇧⌘J)")
                .rillControlProbe("welcome.ask")
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack(spacing: 18) {
                Button("Explore the guide", systemImage: "book") { store.showHelp = true }
                if fresh {
                    Button("Library", systemImage: "books.vertical") { store.openSpaceTab() }
                } else {
                    Button("Response history", systemImage: "clock.arrow.circlepath") {
                        store.showHistory = true
                    }
                    Button("Environments", systemImage: "square.stack.3d.up") {
                        store.showEnvironments = true
                    }
                }
                Spacer()
                Button("Browse all tools", systemImage: "square.grid.2x2") {
                    store.showToolBrowser = true
                }
            }
            .font(.callout.weight(.semibold)).foregroundStyle(RillPalette.accent)
            .buttonStyle(RillInlineButtonStyle()).padding(.vertical, 6)
        }
    }

    private func shortcut(
        _ title: String, detail: String, icon: String, tint: Color, highlight: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .foregroundStyle(
                            highlight ? AnyShapeStyle(RillSpectrum.gradient) : AnyShapeStyle(tint)
                        )
                        .font(.system(size: 19, weight: .medium))
                    if highlight {
                        RillWaveform().frame(height: 38)
                    } else {
                        Spacer()
                    }
                    Image(systemName: "arrow.up.right").font(.callout).foregroundStyle(.secondary)
                }.frame(height: 24).padding(.bottom, 6)
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(highlight ? RillPalette.assistant : RillPalette.response, in: shape)
            .overlay { RillOutline(shape: shape) }
            .contentShape(shape)
        }
        .buttonStyle(ShortcutStyle(tint: tint))
        .accessibilityLabel(title).accessibilityValue(detail)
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
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(tint.opacity(engaged ? 0.65 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
            .shadow(color: tint.opacity(engaged ? 0.22 : 0), radius: 11, y: 5)
            .scaleEffect(moves && configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.5)
            .animation(RillMotion.selection(reduceMotion), value: hovering)
            .animation(RillMotion.transition(reduceMotion), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}
