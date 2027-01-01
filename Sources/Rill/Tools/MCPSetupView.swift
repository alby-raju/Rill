import RillCore
import SwiftUI

struct MCPSetupView: View {
    enum Destination { case chat, providers }
    private enum Client: String {
        case bob = "Bob Shell", desktop = "ChatGPT desktop", other = "Other MCP app"
    }

    @SwiftUI.Environment(\.dismiss) private var dismiss
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var client: Client?
    @ViewState private var folder: URL
    @ViewState private var server = ""
    @ViewState private var ca: URL?
    @ViewState private var editingServer = false
    @ViewState private var ready: MCPSetup?
    @ViewState private var failure: String?
    @ViewState private var busy = false
    let navigate: (Destination) -> Void

    init(folder: URL = MCPSetup.defaultFolder, navigate: @escaping (Destination) -> Void) {
        _folder = ViewState(initialValue: folder)
        self.navigate = navigate
        #if DEBUG
            if RillPreview.isRendering && CommandLine.arguments.contains("assistant-connection") {
                _client = ViewState(initialValue: .other)
            }
        #endif
    }

    private var title: String {
        guard let client else { return "AI assistants" }
        if editingServer { return "Server access" }
        return ready == nil ? client.rawValue : "Start testing in chat"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                if client != nil {
                    Button {
                        failure = nil
                        if editingServer {
                            editingServer = false
                        } else {
                            client = nil
                            ready = nil
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .background(.primary.opacity(0.10), in: Circle())
                            .contentShape(Circle())
                    }
                    .disabled(busy)
                    .buttonStyle(RillInlineButtonStyle(radius: 14))
                    .accessibilityLabel("Back").help("Back")
                    .rillControlProbe("assistant.back")
                    Spacer()
                }
                Text(title).font(.system(size: 24, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader).rillExplain("AI assistants")
                RillGuideButton(.assistantSetup)
                Spacer()
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            }
            .overlay(alignment: .trailing) {
                if busy { ProgressView().controlSize(.small).padding(.trailing, 40) }
            }
            Divider()
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                RillScrollView { content.padding(.trailing, 12) }
            }
            .frame(maxWidth: .infinity, maxHeight: 440, alignment: .topLeading)
            .disabled(busy)
        }
        .padding(.horizontal, 26).padding(.vertical, 20)
        .frame(width: 642)
        .fixedSize(horizontal: false, vertical: true)
        .presentationSizing(.fitted)
        .rillToolControls()
        .interactiveDismissDisabled(busy)
        .animation(RillMotion.transition(reduceMotion), value: client)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let client {
                if editingServer {
                    serverOptions
                } else if let ready {
                    launch(ready, client: client)
                } else {
                    setup(client)
                }
            } else {
                choices
            }
            if let failure { ToolProblem(message: failure) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var providers: String {
        AgentSettings.shared.registrations.map { $0.identity.displayName }
            .formatted(.list(type: .or))
    }

    @ViewBuilder private var choices: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ask Rill").font(.system(size: 20, weight: .bold, design: .rounded))
                RillWaveform().frame(width: 144, height: 40)
            }
            Text("Draft requests and explain responses here with \(providers).")
                .lineSpacing(2)
            HStack {
                Button("Open Ask Rill", systemImage: "sparkles") {
                    navigate(.chat)
                    dismiss()
                }.buttonStyle(RillButtonStyle(emphasis: .primary))
                Button("Choose a provider", systemImage: "slider.horizontal.3") {
                    navigate(.providers)
                    dismiss()
                }.rillControlProbe("assistant.providers")
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: RillSyntax.violet).opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
        VStack(alignment: .leading, spacing: 10) {
            Text("Test from another app").font(.system(size: 18, weight: .bold, design: .rounded))
            Text(
                "Give your assistant an app URL or a spec. Rill handles local sign-in and asks before sending requests, even with this window closed."
            )
            .foregroundStyle(.secondary).lineSpacing(2)
            HStack {
                clientButton(.bob, icon: "terminal")
                clientButton(.desktop, icon: "bubble.left.and.bubble.right")
                clientButton(.other, icon: "puzzlepiece.extension")
            }
        }.padding(.horizontal, 4)
    }

    private func clientButton(_ value: Client, icon: String) -> some View {
        Button(value.rawValue, systemImage: icon) { client = value }
            .rillControlProbe("assistant." + value.rawValue)
    }

    @ViewBuilder private func setup(_ client: Client) -> some View {
        if client == .other {
            heading("Use Rill as a local tool")
            Text(
                "Copy these settings into an app that supports local MCP servers over stdio."
            )
            Text(
                "Uses the mcpServers JSON format. No folder is created."
            )
            .foregroundStyle(.secondary)
        } else {
            heading("A folder just for API testing")
            Text(
                "Open this folder in your assistant to use Rill’s tools. Rill adds settings for Bob Shell and ChatGPT desktop here. You don’t need a code project."
            )
            .lineSpacing(2)
            HStack(spacing: 12) {
                Image(systemName: "folder.fill").font(.title).foregroundStyle(RillPalette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(folder.lastPathComponent).font(.headline).lineLimit(1).truncationMode(
                        .middle)
                    Text(
                        folder == MCPSetup.defaultFolder
                            ? "In your home folder on this Mac"
                            : folder.deletingLastPathComponent().path
                    ).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }.help(folder.path)
                Spacer()
                Button("Change…", action: chooseFolder).buttonStyle(RillButtonStyle(size: .compact))
            }
            .padding(14).background(RillPalette.response, in: RoundedRectangle(cornerRadius: 14))
            Label(
                "Setup leaves existing files alone. It saves no passwords and sends no requests.",
                systemImage: "lock.shield"
            )
            .foregroundStyle(.secondary).font(.callout)
        }
        Button(
            server.isEmpty && ca == nil
                ? "Private server or company certificate" : "Review server restrictions",
            systemImage: "lock"
        ) {
            failure = nil
            editingServer = true
        }.buttonStyle(RillInlineButtonStyle()).foregroundStyle(RillPalette.accent)
            .rillControlProbe("assistant.server")
        Divider()
        HStack {
            Text(
                client == .desktop
                    ? "Requires a local Codex chat in ChatGPT desktop."
                    : client == .bob
                        ? "Requires Bob Shell in Terminal."
                        : "Keep Rill in its current location."
            )
            .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button(
                client == .other ? "Copy MCP settings" : "Set up folder",
                systemImage: client == .other ? "doc.on.doc" : "folder.badge.plus"
            ) {
                install(client)
            }.buttonStyle(RillButtonStyle(emphasis: .primary))
                .rillControlProbe("assistant.setup")
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 19, weight: .semibold, design: .rounded))
    }

    private func chooseFolder() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = folder.lastPathComponent
        panel.prompt = "Choose"
        panel.message = "Choose a new name for your test folder."
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            failure = nil
        }
    }

    @ViewBuilder private var serverOptions: some View {
        heading("Limit testing to one HTTPS server")
        Text(
            "Leave this blank to review each destination in chat. If you enter an address, Rill keeps only its host and port."
        )
        TextField("https://api.example.com", text: $server)
            .accessibilityLabel("Restrict requests to an HTTPS server")
        Text(
            "If your company uses its own certificate authority, enter the server above and choose the CA certificate. Keep the file in place."
        )
        .foregroundStyle(.secondary)
        HStack {
            Button("Choose CA file…", systemImage: "lock.doc") {
                let panel = NSOpenPanel()
                if panel.runModal() == .OK { ca = panel.url }
            }
            if let ca {
                Text(ca.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Button("Remove") { self.ca = nil }
            }
        }
        Divider()
        HStack {
            Spacer()
            Button("Return to setup") { editingServer = false }
                .buttonStyle(RillButtonStyle(emphasis: .primary))
        }
    }

    @ViewBuilder private func launch(_ project: MCPSetup, client: Client) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                client == .other ? "MCP settings copied" : "Your folder is ready",
                systemImage: "checkmark.circle.fill"
            )
            .font(.headline).foregroundStyle(RillPalette.accent)
            switch client {
            case .bob:
                Text(
                    "Paste the command in Terminal and press Return. Review the folder trust prompt before starting a chat."
                )
            case .desktop:
                Text(
                    "Open the folder in ChatGPT desktop. Review the trust prompt, then start a local Codex chat."
                )
            case .other:
                Text(
                    "Paste the settings in your app. Review the connection and start a chat with Rill available as a tool."
                )
            }
            if client != .other {
                HStack {
                    if client == .bob {
                        Button("Copy Bob Shell command", systemImage: "terminal") {
                            MessageClipboard.copy(project.bobCommand)
                        }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                        .rillControlProbe("assistant.command")
                    } else {
                        Button("Open in ChatGPT", systemImage: "arrow.up.forward.app") {
                            openDesktop(project)
                        }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                    }
                    Button("Show folder", systemImage: "folder") {
                        NSWorkspace.shared.open(project.folder)
                    }
                    .help(project.folder.path)
                }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Replace the URL with your own").font(.headline)
                Spacer()
                Button("Copy prompt", systemImage: "doc.on.doc") {
                    MessageClipboard.copy(project.examplePrompt)
                }
                .buttonStyle(RillButtonStyle(size: .compact))
                .rillControlProbe("assistant.prompt")
            }
            Text(project.examplePrompt).lineSpacing(2).textSelection(.enabled)
        }
        .padding(16).background(
            RillPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        Label(
            "Enter credentials only in Rill’s local dialog. Matching requests share sign-in until you change specs, clear sign-in or end the session.",
            systemImage: "lock.shield"
        )
        .font(.callout).foregroundStyle(.secondary)
    }

    private func openDesktop(_ project: MCPSetup) {
        Task {
            let workspace = NSWorkspace.shared
            do {
                guard
                    let app = workspace.urlForApplication(withBundleIdentifier: "com.openai.codex")
                else { throw CocoaError(.fileNoSuchFile) }
                _ = try await workspace.open(
                    [project.folder], withApplicationAt: app, configuration: .init())
                failure = nil
            } catch {
                failure =
                    "Use Show folder, then open that folder as a local Codex project in ChatGPT desktop."
            }
        }
    }

    private func install(_ client: Client) {
        failure = nil
        busy = true
        var executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/rill")
        #if DEBUG
            if Bundle.main.bundleURL.pathExtension != "app", let current = Bundle.main.executableURL
            {
                executable = current.deletingLastPathComponent().appendingPathComponent("RillCLI")
            }
        #endif
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let work = Task.detached { [folder, ca, executable] in
            let project = try MCPSetup(
                executable: executable, folder: folder, server: address.isEmpty ? nil : address,
                ca: ca)
            if client != .other { try project.install() }
            return project
        }
        Task {
            defer { busy = false }
            do {
                let project = try await work.value
                if client == .other
                    && !MessageClipboard.copy(
                        String(decoding: project.stdioConfiguration, as: UTF8.self))
                {
                    failure = "Couldn’t copy the settings. Try again."
                    return
                }
                ready = project
            } catch { failure = error.localizedDescription }
        }
    }
}
