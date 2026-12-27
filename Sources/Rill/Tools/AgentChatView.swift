import RillCore
import SwiftUI

private let spectrum = LinearGradient(
    colors: [RillPalette.accent, .cyan, RillPalette.info, .purple],
    startPoint: .leading, endPoint: .trailing)

struct AskRillButton: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Label {
                Text("Ask Rill").font(.callout.weight(.semibold))
            } icon: {
                Image(systemName: "sparkles").foregroundStyle(spectrum)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(spectrum.opacity(0.11), in: Capsule())
            .overlay(Capsule().stroke(spectrum.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .help("Plan an API test in chat (⇧⌘J)")
    }
}

struct AgentChatView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @StateObject private var chat: AgentChat

    init(session: AgentChat? = nil) {
        _chat = StateObject(wrappedValue: session ?? AgentChat())
    }
    @ViewState private var settings = false
    @FocusState private var composing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                setup.disabled(chat.locked)
                Divider()
                VStack(spacing: 0) {
                    conversation
                    composer
                }
                .background(RillPalette.canvas)
            }
        }
        .background(RillPalette.chrome)
        .rillSheetFrame(width: 940, height: 680)
        .onDisappear {
            chat.reset()
            chat.key = ""
        }
        .interactiveDismissDisabled(chat.busy)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkles").font(.title2).foregroundStyle(spectrum)
            Text("Ask Rill").font(.title3.bold())
            Divider().frame(height: 18)
            Picker("Provider", selection: $chat.provider) {
                ForEach(AgentPlanner.Provider.allCases, id: \.self) { provider in
                    Text(provider.rawValue).tag(provider)
                }
            }
            .labelsHidden().fixedSize().disabled(chat.locked)
            .onChange(of: chat.provider) { _, provider in
                settings = provider != .local
            }
            Button("Provider settings", systemImage: "slider.horizontal.3") { settings.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.plain).help("Provider settings")
                .disabled(chat.locked)
                .popover(isPresented: $settings) { providerSettings }
            Spacer()
            Button("New chat", systemImage: "square.and.pencil") { chat.reset() }
                .buttonStyle(.plain).disabled(chat.locked || chat.messages.isEmpty)
                .help("Clear this conversation and keep your test setup")
            Button("Done") { dismiss() }.disabled(chat.busy)
                .keyboardShortcut(.cancelAction)
        }.padding(.horizontal, 22).padding(.vertical, 14)
    }

    private var providerSettings: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(chat.provider.rawValue).font(.title3.bold())
            switch chat.provider {
            case .bob:
                Text(
                    "Use a trusted Bob Shell installation and an IBM inference key. A general key also needs a team ID. IBM usage charges and policies may apply."
                )
                Button("Choose bob…") {
                    if let url = openFile(json: false) { chat.program = url }
                }
                Text(chat.program?.path ?? "Bob Shell not found").font(.caption.monospaced())
                    .foregroundStyle(.secondary).textSelection(.enabled)
                SecureField("API key for this chat", text: $chat.key)
                TextField("Team ID for a general key", text: $chat.team)
                Link(
                    "IBM installation guide",
                    destination: URL(
                        string: "https://bob.ibm.com/docs/shell/getting-started/install-and-setup")!
                )
            case .local:
                Text(
                    "Quick commands work offline with the example phrases. Choose IBM Bob, Apple Intelligence or Ollama to interpret other wording."
                )
            case .ollama:
                Text("Start Ollama on this Mac and enter the exact name of an installed model.")
                TextField("Model name", text: $chat.model)
            case .device:
                Text("Enable Apple Intelligence on a supported Mac with macOS 26 or later.")
            }
            Text(
                "Settings last until you close Ask Rill. Keep private information out of your message."
            )
            .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done") { settings = false }
            }
        }.fixedSize(horizontal: false, vertical: true).padding(22).frame(width: 355)
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Text("Test setup").font(.headline)
                    ForEach(AgentChat.Source.allCases, id: \.self) { choice in
                        let selected = chat.source == choice
                        Button {
                            if chat.source != choice {
                                chat.source = choice
                                chat.address = ""
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: choice.icon).frame(width: 16)
                                Text(choice.rawValue).fontWeight(.medium)
                                Spacer()
                                if selected { Image(systemName: "checkmark") }
                            }
                            .padding(10)
                            .foregroundStyle(selected ? RillPalette.accent : Color.primary)
                            .background(
                                selected ? RillPalette.accent.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    context
                    Divider().padding(.vertical, 3)
                    Text(chat.source == .address ? "Request URL" : "Target server").fontWeight(
                        .semibold)
                    TextField(
                        chat.source == .address
                            ? "https://api.example.com/health" : "https://api.example.com",
                        text: $chat.address, axis: .vertical
                    )
                    .textFieldStyle(.plain).lineLimit(1...4)
                    .padding(10).background(
                        RillPalette.canvas, in: RoundedRectangle(cornerRadius: 9)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(RillPalette.line))
                    .accessibilityLabel(chat.source == .address ? "Request URL" : "Target server")
                    Text(
                        chat.source == .address
                            ? "Enter a full URL here or include it in your message."
                            : "Use just the server and optional port. Rill keeps each request path."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("Review before sending", systemImage: "checkmark.shield")
                    .font(.callout.weight(.semibold)).foregroundStyle(RillPalette.accent)
                Text("Rill checks the plan and waits for your approval before contacting the API.")
                    .font(.callout).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true).padding(20)
        }.frame(width: 260)
    }

    @ViewBuilder private var context: some View {
        switch chat.source {
        case .current:
            Text(store.selected?.name ?? "Open a request in Workbench first.")
                .fontWeight(.medium).lineLimit(2)
            Text(store.environment?.name ?? "No active environment").foregroundStyle(.secondary)
        case .file:
            Button(chat.collection?.lastPathComponent ?? "Choose JSON…") {
                if let url = openFile(json: true) {
                    chat.collection = url
                    chat.environment = nil
                }
            }.lineLimit(1).truncationMode(.middle)
            Text("Postman v2 collection or Rill workspace").font(.callout).foregroundStyle(
                .secondary)
            HStack {
                Button(chat.environment?.lastPathComponent ?? "Add Postman environment…") {
                    if let url = openFile(json: true) { chat.environment = url }
                }.lineLimit(1).truncationMode(.middle)
                if chat.environment != nil {
                    Button("Remove environment", systemImage: "xmark.circle") {
                        chat.environment = nil
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
        case .address:
            EmptyView()
        }
    }

    private func openFile(json: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if json { panel.allowedContentTypes = [.json] }
        return panel.runModal() == .OK ? panel.url : nil
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    if chat.messages.isEmpty { welcome }
                    ForEach(chat.messages) { message in
                        AgentMessageView(message: message)
                    }
                    if let run = chat.plan {
                        AgentReviewView(run: run, edit: chat.edit, approve: chat.approve)
                    }
                    if chat.busy {
                        VStack(spacing: 8) {
                            HStack {
                                if chat.total == 0 { ProgressView().controlSize(.small) }
                                Text(chat.status).lineLimit(2)
                                Spacer()
                                if chat.total > 0 {
                                    Text("\(chat.completed) of \(chat.total)").monospacedDigit()
                                }
                                Button("Stop", systemImage: "stop.fill") { chat.stop() }
                            }
                            if chat.total > 0 {
                                ProgressView(
                                    value: Double(chat.completed), total: Double(chat.total)
                                )
                                .tint(RillPalette.accent)
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }.padding(.horizontal, 30).padding(.top, 20)
            }
            .onChange(of: chat.scrollID) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private var welcome: some View {
        VStack(spacing: 12) {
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
                            control1: CGPoint(x: w * 0.23, y: y + 92 * (n - 0.5)),
                            control2: CGPoint(x: w * 0.32, y: y - 106 * n))
                        path.addCurve(
                            to: CGPoint(x: w, y: y),
                            control1: CGPoint(x: w * 0.68, y: y + 106 * n),
                            control2: CGPoint(x: w * 0.77, y: y - 92 * (n - 0.5)))
                        context.stroke(
                            path,
                            with: .linearGradient(
                                Gradient(colors: [.clear, .mint, .cyan, .purple, .clear]),
                                startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 0.8)
                    }
                }
                Image(systemName: "sparkles").font(.system(size: 30, weight: .medium))
                    .foregroundStyle(spectrum)
                    .frame(width: 68, height: 68)
                    .background(RillPalette.canvas, in: Circle())
                    .overlay(Circle().stroke(spectrum.opacity(0.65)))
                    .shadow(color: .cyan.opacity(0.32), radius: 20)
            }
            .frame(height: 120).accessibilityHidden(true)
            Text("What would you like to test?").font(
                .system(size: 26, weight: .semibold, design: .rounded))
            Text("Choose a source, then describe the run.").foregroundStyle(.secondary)
            VStack(spacing: 10) {
                example(
                    "paperplane", chat.source == .file ? "Run this collection" : "Run this request")
                example("waveform.path.ecg", "Load test 20 requests with concurrency 2")
            }.frame(maxWidth: 406).padding(.top, 12)
        }.padding(.top, 14)
    }

    private func example(_ icon: String, _ title: String) -> some View {
        Button {
            chat.prompt = title
            composing = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 20).foregroundStyle(RillPalette.info)
                Text(title)
                Spacer()
                Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
            }.padding(14).background(
                RillPalette.info.opacity(0.07), in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(RillPalette.line))
        }.buttonStyle(.plain)
    }

    private var composer: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 14) {
                TextField("Describe a request or load test…", text: $chat.prompt, axis: .vertical)
                    .textFieldStyle(.plain).font(.body).lineLimit(2...4)
                    .focused($composing)
                Button {
                    chat.submit(store)
                } label: {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold))
                        .frame(width: 34, height: 34).foregroundStyle(RillPalette.canvas)
                        .background(chat.empty ? Color.secondary : RillPalette.accent, in: Circle())
                }
                .buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command)
                .help("Prepare plan (⌘Return)").accessibilityLabel("Prepare plan")
                .disabled(chat.empty)
            }.padding(16).background(RillPalette.chrome, in: RoundedRectangle(cornerRadius: 18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18).stroke(
                        spectrum.opacity(composing ? 0.9 : 0.45))
                )
                .disabled(chat.locked)
            Text(
                chat.provider == .local
                    ? "Quick commands work offline. Choose an AI provider for more flexible wording."
                    : "\(chat.provider.rawValue) receives your instruction. Keep secrets out of chat."
            )
            .font(.caption).foregroundStyle(.secondary)
        }.padding(.horizontal, 26).padding(.bottom, 18).padding(.top, 8)
    }
}
