import RillCore
import SwiftUI

/// The draft, inherited variables and profile metadata all affect the prepared request.
struct LiveRequestPreview: View {
    @EnvironmentObject private var store: WorkbenchStore
    private struct Input: Equatable, Sendable {
        var request: RequestDraft?
        var environment: RillCore.Environment?
        var profiles: [AuthenticationProfile]
    }
    private enum State {
        case empty, waiting, ready(RequestPreview), problem(String)
    }
    @ViewState private var state = State.empty

    var body: some View {
        let input = Input(
            request: store.selected, environment: store.environment,
            profiles: store.workspace.authProfiles ?? [])
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch state {
                case .empty:
                    Label("Start with a URL", systemImage: "link").font(.headline)
                    Text(
                        "Press ⌘L to enter an endpoint. Review the request here before sending it with ⌘↵."
                    )
                    .foregroundStyle(.secondary)
                case .waiting: ProgressView().controlSize(.small)
                case .problem(let message):
                    Label("Check the request", systemImage: "exclamationmark.circle").font(
                        .headline)
                    Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Manage variables…") { store.showEnvironments = true }
                case .ready(let snapshot):
                    let summary = snapshot.summary
                    HStack {
                        Text(summary.method).font(.system(.callout, design: .monospaced).bold())
                            .foregroundStyle(RillPalette.accent)
                        Spacer()
                        Label("Offline", systemImage: "eye").font(.caption).foregroundStyle(
                            .secondary)
                    }
                    Text(
                        String(summary.url.prefix(4096))
                            + (summary.url.utf8.count > 4096 ? "…" : "")
                    )
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    Divider()
                    HStack {
                        Text("Headers").font(.headline)
                        Spacer()
                        Text(
                            snapshot.deferredUpload
                                ? "Upload at send"
                                : snapshot.deferredSecrets
                                    ? "Credentials at send"
                                    : summary.bodyBytes.map { "\($0) body bytes" } ?? "No body"
                        )
                        .foregroundStyle(.secondary)
                    }
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(summary.headers) { header in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(String(header.name.prefix(120))).fontWeight(.medium).lineLimit(
                                    2)
                                Spacer(minLength: 4)
                                Text(String(header.value.prefix(512))).foregroundStyle(.secondary)
                                    .lineLimit(4)
                            }.textSelection(.enabled)
                        }
                    }.font(.system(.callout, design: .monospaced))
                    Divider()
                    Text(
                        "Query and custom header values are masked. Cookies, files and secrets are applied at send. Dynamic values can change."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Code snippets…") { store.showCommandExport = true }
                        Button("Cookies…") { store.showCookies = true }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }
        .task(id: input) {
            guard let draft = input.request,
                !draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                state = .empty
                return
            }
            state = .waiting
            do {
                try await Task.sleep(for: .milliseconds(180))
                let task = Task.detached(priority: .userInitiated) {
                    try RequestEngine.preview(
                        draft, environment: input.environment, profiles: input.profiles)
                }
                let result = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
                try Task.checkCancellation()
                state = .ready(result)
            } catch {
                if !Task.isCancelled { state = .problem(error.localizedDescription) }
            }
        }
    }
}

struct VariableNavigator: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var address: String
    @ViewState private var filter = ""
    @ViewState private var expanded = false
    @FocusState private var searching: Bool

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            Image(systemName: "curlybraces")
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
        .keyboardShortcut("v", modifiers: [.command, .option])
        .help("Insert a variable or go to its definition (⌥⌘V)")
        .accessibilityLabel("Browse environment variables")
        .popover(isPresented: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text(store.environment?.name ?? "Variables").font(.headline)
                TextField("Find a variable", text: $filter).focused($searching)
                let names = WorkflowEngine.variables(in: store.environment).keys.sorted().filter {
                    filter.isEmpty || $0.localizedCaseInsensitiveContains(filter)
                }
                if names.isEmpty {
                    Text("No matching variables").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(names, id: \.self) { name in
                                HStack {
                                    Button {
                                        address += "{{" + name + "}}"
                                        expanded = false
                                    } label: {
                                        Text("{{" + name + "}}").lineLimit(1)
                                            .font(.system(.body, design: .monospaced))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }.buttonStyle(.plain).help("Append to the URL")
                                    Button {
                                        expanded = false
                                        store.revealVariable(name)
                                    } label: {
                                        Image(systemName: "arrow.up.forward.square")
                                    }
                                    .help("Go to definition").accessibilityLabel(
                                        "Go to definition of \(name)")
                                }
                            }
                        }
                    }.frame(maxHeight: 240)
                }
                Divider()
                Button("Manage environments…") {
                    expanded = false
                    store.showEnvironments = true
                }
            }.padding(14).frame(width: 310).onAppear {
                filter = ""
                searching = true
            }
        }
    }
}
