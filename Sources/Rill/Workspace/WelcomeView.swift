import SwiftUI

struct LaunchView: View {
    var status: String
    var loading = true
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(systemName: "water.waves").font(.system(size: 50, weight: .medium))
                .foregroundStyle(RillPalette.accent)
                .frame(width: 100, height: 100)
                .modifier(RillGlassSurface(cornerRadius: 26))
            Text("rill").font(.system(size: 38, weight: .bold, design: .rounded)).padding(.top, 20)
            Text("Your API workspace").font(.system(size: 15)).foregroundStyle(.secondary).padding(
                .top, 6)
            HStack(spacing: 10) {
                if loading && !reduceMotion {
                    ProgressView().controlSize(.small)
                } else if !loading {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(RillPalette.accent)
                }
                Text(status).font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(.top, 35).accessibilityElement(children: .combine)
            Spacer()
            Label("Local workspace · Ready when you are", systemImage: "lock.shield").font(.caption)
                .foregroundStyle(.secondary).padding(.bottom, 28)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(RillGlassBackdrop())
            .accessibilityLabel(loading ? "Opening Rill" : "Rill is ready").accessibilityValue(
                status)
    }
}

struct WelcomeView: View {
    @EnvironmentObject private var store: WorkbenchStore

    var body: some View {
        GeometryReader { viewport in
            let compact = viewport.size.height < 680 || viewport.size.width < 800
            RillScrollView {
                VStack(alignment: .leading, spacing: compact ? 24 : 36) {
                    introduction(compact: compact)
                    AskRillHero(expanded: !compact)
                    tools
                }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(.horizontal, compact ? 36 : 64)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
        }
        .background(WelcomeBackdrop())
    }

    private func introduction(compact: Bool) -> some View {
        let fresh = store.workspace.requests.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            Text(fresh ? "Welcome to Rill" : "Welcome back")
                .font(.system(size: compact ? 36 : 46, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text(
                fresh
                    ? "Start with a blank request, a template or a command."
                    : "Create a request or pick up where you left off."
            )
            .font(.system(size: compact ? 14 : 16)).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                NewRequestControl().fixedSize()
                Button("Import request", systemImage: "square.and.arrow.down") {
                    store.showCommandImport = true
                }.buttonStyle(RillButtonStyle())
                    .help("Import a cURL or HTTPie command")
            }.padding(.top, 8)
        }
    }

    private var tools: some View {
        let requests = store.workspace.requests.count
        let collections = store.workspace.collections.count
        let summary =
            (requests == 1 ? "1 request" : "\(requests) requests") + " · "
            + (collections == 1 ? "1 collection" : "\(collections) collections")
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Workspace tools")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Browse all", systemImage: "square.grid.2x2") {
                    store.showToolBrowser = true
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .accessibilityLabel("Browse all workspace tools")
            }
            HStack(spacing: 12) {
                shortcut(
                    "Library", detail: summary, icon: "books.vertical", tint: RillPalette.accent
                ) {
                    store.openSpaceTab()
                }
                shortcut(
                    "Response history", detail: "Inspect and compare",
                    icon: "clock.arrow.circlepath", tint: RillPalette.info
                ) {
                    store.showHistory = true
                }
                shortcut(
                    "Environments", detail: "Manage variables", icon: "square.stack.3d.up",
                    tint: Color(nsColor: RillSyntax.violet)
                ) {
                    store.showEnvironments = true
                }
            }.fixedSize(horizontal: false, vertical: true)
            Button("Explore the guide", systemImage: "book") { store.showHelp = true }
                .font(.callout.weight(.medium))
                .foregroundStyle(RillPalette.accent)
                .buttonStyle(RillInlineButtonStyle()).padding(.top, 6)
        }
    }

    private func shortcut(
        _ title: String, detail: String, icon: String, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon).foregroundStyle(tint)
                        .font(.system(size: 19, weight: .medium))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.callout).foregroundStyle(.secondary)
                }.frame(height: 24).padding(.bottom, 6)
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RillPalette.response, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RillOutline(shape: RoundedRectangle(cornerRadius: 16)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 16))
        .accessibilityLabel(title).accessibilityValue(detail)
    }
}

/// Decorative contour lines stay clear of the title and controls.
private struct WelcomeBackdrop: View {
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RillPalette.request.overlay(alignment: .topTrailing) {
            if !opaque && contrast != .increased {
                ZStack(alignment: .topTrailing) {
                    RadialGradient(
                        colors: [RillPalette.accent.opacity(0.14), .clear],
                        center: .topTrailing, startRadius: 0, endRadius: 500)
                    Canvas { context, size in
                        let w = size.width
                        let h = size.height
                        let colors = Gradient(colors: [
                            .clear, RillPalette.accent, .cyan, RillPalette.info,
                        ])
                        for index in 0..<36 {
                            let t = CGFloat(index) / 35
                            var path = Path()
                            path.move(to: CGPoint(x: 0, y: h * (0.68 + 0.32 * t)))
                            path.addCurve(
                                to: CGPoint(x: w, y: h * (0.52 - 0.72 * t)),
                                control1: CGPoint(x: w * 0.42, y: h * (0.84 - 1.12 * t)),
                                control2: CGPoint(x: w * 0.58, y: h * (0.10 + 0.85 * t)))
                            context.stroke(
                                path,
                                with: .linearGradient(
                                    colors,
                                    startPoint: .zero, endPoint: CGPoint(x: w, y: 0)),
                                lineWidth: 0.8)
                        }
                    }
                    .opacity(0.43)
                    .mask(
                        LinearGradient(
                            colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom)
                    )
                    .frame(maxWidth: 760, maxHeight: 340)
                    .containerRelativeFrame(.horizontal) { width, _ in width * 0.55 }
                }
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct AskRillHero: View {
    var expanded = false
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    private let spectrum = LinearGradient(
        colors: [.mint, .cyan, .purple], startPoint: .leading, endPoint: .trailing)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            Button {
                store.openAgentChat()
            } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 9) {
                            Text("Ask Rill")
                                .font(
                                    .system(
                                        size: expanded ? 32 : 26, weight: .semibold,
                                        design: .rounded))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RillPalette.accent)
                        }
                        Text(
                            "Explain a request, draft a JSON body or plan an API test."
                        )
                        .font(.system(size: expanded ? 15 : 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: expanded ? 380 : 325, alignment: .leading)
                    .padding(.bottom, RillControlSize.standard.height + 16)
                    AgentWave().frame(maxWidth: .infinity).frame(height: expanded ? 150 : 112)
                }
                .padding(.horizontal, expanded ? 32 : 24).padding(.vertical, expanded ? 28 : 22)
                .contentShape(shape)
            }
            .buttonStyle(RillInlineButtonStyle(radius: 20))
            .accessibilityLabel("Ask Rill")
            .accessibilityHint("Open your AI assistant for API testing.")
            .help("Open Ask Rill (⇧⌘J)")

            HStack(spacing: RillSpacing.controls) {
                Button("Explore Ask Rill", systemImage: "sparkles") {
                    store.openAgentChat(prompt: "What can you do?")
                }
                .help("Ask about API testing and editing")
                Button("Run a load test", systemImage: "waveform.path.ecg") {
                    store.openAgentChat(prompt: "Load test 20 requests with concurrency 2")
                }
                .help("Start with 20 requests and up to 2 at once")
            }
            .buttonStyle(RillButtonStyle())
            .padding(.leading, expanded ? 32 : 24).padding(.bottom, expanded ? 28 : 20)
        }
        .background {
            shape.fill(RillPalette.response)
                .overlay(shape.fill(spectrum.opacity(contrast == .increased ? 0.04 : 0.12)))
        }
        .overlay {
            shape.strokeBorder(spectrum.opacity(contrast == .increased ? 0.9 : 0.42))
                .allowsHitTesting(false)
        }
    }
}
