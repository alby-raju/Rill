import RillCore
import SwiftUI

struct CommandExportView: View {
    @PayloadTextSize private var payloadSize
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<CommandTarget> private var target = .curl
    @ViewState<Bool> private var clientSnippet = false
    @ViewState<ClientTarget> private var clientTarget = .requests
    @ViewState<Bool> private var includeCredentials = false
    @ViewState<String> private var output = ""
    @ViewState<String?> private var error: String?
    @ViewState<Bool> private var generating = false
    @ViewState<UUID> private var generation = UUID()
    @ViewState<Task<Void, Never>?> private var workerTask: Task<Void, Never>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RillDialogHeading(
                title: "Generate command or client",
                detail: "Create a runnable example locally without sending the request.",
                icon: "terminal", artwork: .command, guide: .commandExport)
            HStack(spacing: RillSpacing.controls) {
                RillSegments(
                    title: "Output", selection: $clientSnippet,
                    options: [(false, "Command"), (true, "Client program")],
                    icons: [false: "terminal", true: "chevron.left.forwardslash.chevron.right"]
                ).frame(width: 286)
                Spacer()
                Text(clientSnippet ? "Library" : "Target").font(.callout).foregroundStyle(
                    .secondary)
                if clientSnippet {
                    RillSelect(
                        title: "Client", value: clientTarget.rawValue, selection: $clientTarget,
                        options: ClientTarget.allCases.map { ($0, $0.rawValue) }
                    ).frame(width: 210)
                } else {
                    RillSegments(
                        title: "Target", selection: $target,
                        options: CommandTarget.allCases.map { ($0, $0.rawValue) }
                    ).frame(width: 210)
                }
            }
            privacyOptions
            outputPanel
            RillToolFooter {
                Label("Review the output before copying or sharing.", systemImage: "eye")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(
                    generating ? "Generating…" : "Generate from current request", action: generate
                )
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .disabled(generating || store.selected == nil)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.review, scrolling: true)
            .onChange(of: target) { _, _ in clear() }
            .onChange(of: clientTarget) { _, _ in clear() }
            .onChange(of: clientSnippet) { _, _ in clear() }
            .onChange(of: store.selected) { _, _ in clear() }
            .onChange(of: store.environment) { _, _ in clear() }
            .onChange(of: store.workspace.authProfiles) { _, _ in clear() }
            .onChange(of: store.workspace.namedSecrets) { _, _ in clear() }
            .onChange(of: includeCredentials) { _, _ in clear() }
            .onChange(of: store.selection) { _, _ in clear() }
            .onDisappear { clear() }
    }

    private var privacyOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(
                    "Include auth, cookie, API key and masked variable values",
                    isOn: $includeCredentials
                ).rillExplain("Include auth, cookie, API key and masked variable values")
                    .font(.body.weight(.medium))
                Spacer()
                Label(
                    includeCredentials ? "Sensitive values" : "Masking on",
                    systemImage: includeCredentials ? "lock.open.fill" : "lock.fill"
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(
                    includeCredentials ? Color(nsColor: RillSyntax.amber) : RillPalette.accent)
            }
            Text(
                "Generation runs enabled native pre-hooks, resolves variables and secrets, and may read selected files. Even with masking on, URL queries, bodies, file paths and custom headers can contain secrets."
            ).font(.callout).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
        }
        .padding(.horizontal, RillSpacing.section).padding(.vertical, 11)
        .background(
            includeCredentials ? Color.orange.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: 16)
        )
        .rillToolPanel()
    }

    private var outputPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: RillSpacing.controls) {
                if let request = store.selected {
                    RequestMethodBadge(method: request.method.rawValue).lineLimit(1)
                    Text(request.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        .help(request.name)
                    if let environment = store.environment {
                        Label(environment.name, systemImage: "square.stack.3d.up")
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            .help(environment.name)
                    }
                }
                Spacer(minLength: 0)
                PayloadZoom()
                CopyButton(
                    clientSnippet ? "Copy Client" : "Copy Command", systemImage: "doc.on.doc"
                ) {
                    MessageClipboard.copy(output)
                }.fixedSize().disabled(output.isEmpty)
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 8)
            .rillControls(size: .compact)
            Divider()
            Group {
                if generating {
                    ProgressView("Generating…").controlSize(.small)
                } else if let error {
                    RillScrollView {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(RillPalette.destructive).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(RillSpacing.section)
                    }
                } else if output.isEmpty {
                    RillToolEmpty(
                        title: clientSnippet
                            ? "\(clientTarget.rawValue) program" : "\(target.rawValue) command",
                        detail: outputHint,
                        icon: clientSnippet ? "chevron.left.forwardslash.chevron.right" : "terminal"
                    )
                } else {
                    ResponseTextView(
                        text: output, fontSize: payloadSize, findTrigger: 0, highlight: false,
                        previewLabel: clientSnippet ? "Generated client" : "Generated command",
                        requestFormat: clientSnippet ? .client(clientTarget) : .command(target))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.rillToolPanel()
    }

    private var outputHint: String {
        if store.selected == nil { return "Select a request to generate an example." }
        if clientSnippet {
            return
                "Clients embed bodies up to 1 MiB and disable redirects. TLS profiles aren’t supported."
        }
        if target == .httpie {
            return "HTTPie commands can’t include binary files, multipart bodies or TLS profiles."
        }
        return "cURL keeps binary file paths. Multipart bodies and TLS profiles aren’t supported."
    }

    private func generate() {
        guard let request = store.selected else { return }
        let environment = store.environment
        let profiles = store.workspace.authProfiles ?? []
        let secrets = NamedSecretResolver(catalog: store.workspace.namedSecrets ?? [])
        let target = target
        let include = includeCredentials
        let client = clientSnippet
        let clientTarget = clientTarget
        clear()
        let id = generation
        generating = true
        error = nil
        workerTask = Task {
            let worker = Task.detached {
                if client {
                    let frozen = try FrozenClientRequest.capture(
                        request, environment: environment, includeCredentials: include,
                        profiles: profiles, secrets: secrets)
                    return try ClientSnippetGenerator.generate(frozen, target: clientTarget)
                }
                return try CommandGenerator.generate(
                    request, environment: environment, target: target,
                    includeCredentials: include, profiles: profiles, secrets: secrets)
            }
            do {
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                if generation == id && !Task.isCancelled {
                    if store.selected == request && store.environment == environment
                        && (store.workspace.authProfiles ?? []) == profiles
                        && (store.workspace.namedSecrets ?? []) == secrets.catalog
                    {
                        output = result
                    } else {
                        error =
                            "The request, environment or auth configuration changed. Generate again."
                    }
                }
            } catch {
                if generation == id && !Task.isCancelled {
                    self.error = error.localizedDescription
                }
            }
            if generation == id { generating = false }
        }
    }

    private func clear() {
        generation = UUID()
        workerTask?.cancel()
        workerTask = nil
        output = ""
        error = nil
        generating = false
    }
}
