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
        GeometryReader { geometry in
            RillScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "water.waves").font(.system(size: 27, weight: .medium))
                            .foregroundStyle(RillPalette.accent)
                            .frame(width: 54, height: 54)
                            .modifier(RillGlassSurface())
                        Text(
                            store.workspace.requests.isEmpty
                                ? "A fresh start for your APIs." : "Back to your flow."
                        ).font(.system(size: 30, weight: .semibold, design: .rounded))
                        Text(
                            "Build a request, explore a response, and keep everything in one local workspace."
                        )
                        .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)
                        HStack(spacing: RillSpacing.controls) {
                            NewRequestControl().fixedSize()
                            Button {
                                store.showCommandImport = true
                            } label: {
                                Label("Import request", systemImage: "square.and.arrow.down")
                            }.buttonStyle(RillButtonStyle())
                        }.padding(.top, 5)
                    }
                    AskRillHero()
                    entry(
                        "Workspace tools",
                        detail:
                            "Browse request setup, session history, protocol workbenches and workspace files.",
                        icon: "square.grid.2x2"
                    ) { store.showToolBrowser = true }
                    HStack(spacing: 16) {
                        let requests = store.workspace.requests.count
                        let collections = store.workspace.collections.count
                        Label(
                            requests == 1 ? "1 request" : "\(requests) requests",
                            systemImage: "arrow.up.right")
                        Label(
                            collections == 1 ? "1 collection" : "\(collections) collections",
                            systemImage: "folder")
                        Spacer()
                        Button("Explore the guide") { store.showHelp = true }.buttonStyle(
                            RillInlineButtonStyle()
                        )
                        .foregroundStyle(RillPalette.accent)
                    }.font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: 710, alignment: .leading)
                    .padding(.horizontal, 40).padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(RillGlassBackdrop())
    }
    private func entry(_ title: String, detail: String, icon: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(RillPalette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(RillButtonStyle(size: .row)).accessibilityLabel(title).accessibilityHint(
            detail)
    }
}

struct AskRillHero: View {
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
                                .font(.system(size: 26, weight: .semibold, design: .rounded))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RillPalette.accent)
                        }
                        Text(
                            "Ask AI to explain a request, draft a payload or test your API."
                        )
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 325, alignment: .leading)
                    .padding(.bottom, RillControlSize.standard.height + 16)
                    AgentWave().frame(maxWidth: .infinity).frame(height: 112)
                }
                .padding(.horizontal, 24).padding(.vertical, 22)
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
            .padding(.leading, 24).padding(.bottom, 20)
        }
        .background {
            shape.fill(RillPalette.chrome)
                .overlay(shape.fill(spectrum.opacity(contrast == .increased ? 0.04 : 0.1)))
        }
        .overlay {
            shape.strokeBorder(spectrum.opacity(contrast == .increased ? 0.9 : 0.42))
                .allowsHitTesting(false)
        }
    }
}
