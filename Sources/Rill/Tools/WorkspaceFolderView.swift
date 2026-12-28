import RillCore
import SwiftUI

struct WorkspaceFolderView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var folder: URL?
    @ViewState private var selection = FolderSelection()
    @ViewState private var plan: WorkspaceFolderSync?
    @ViewState private var reviewedGeneration: UUID?
    @ViewState private var busy = false
    @ViewState private var message = ""
    @ViewState private var preview = ""
    @ViewState private var showPreview = false

    var body: some View {
        RillScrollView {
            VStack(alignment: .leading, spacing: 12) {
                RillSection(
                    title: "Sync folder",
                    subtitle:
                        "Choose a dedicated folder on this Mac or in storage you already sync. Rill checks and transfers only when asked. Wait for the other device to finish syncing before continuing.",
                    icon: "folder"
                ) {
                    HStack(spacing: RillSpacing.controls) {
                        Button("Choose folder…") { choose() }
                        Text(folder?.path ?? "No folder selected").lineLimit(1).truncationMode(
                            .middle
                        )
                        .textSelection(.enabled)
                        Spacer()
                        if store.linkedFolder != nil {
                            Button("Unlink") {
                                store.forgetSyncFolder()
                                load()
                                message = "Disconnected. Both copies remain in place."
                            }
                            .help("Remove the local link without deleting any files.")
                        }
                        Button("Show recovery copies") {
                            NSWorkspace.shared.open(store.syncRecovery)
                        }
                        .disabled(!FileManager.default.fileExists(atPath: store.syncRecovery.path))
                    }
                    if let link = store.linkedFolder {
                        Text("Last transfer \(link.date.formatted()) · \(link.folder.path)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                SyncSelection(selection: $selection)
                HStack(spacing: RillSpacing.controls) {
                    Button("Review status", systemImage: "arrow.triangle.2.circlepath") { check() }
                        .disabled(folder == nil)
                    if busy { ProgressView().controlSize(.small) }
                    if let plan {
                        RillToolStatus(title: plan.status.rawValue, active: plan.status == .current)
                        Spacer()
                        if plan.status.canPublish || plan.status.canImport {
                            Button("Review JSON…") { showPreview = true }
                            Button(actionTitle(plan)) { confirm(plan) }
                                .disabled(
                                    store.hasUnsavedChanges || store.dirtyCount > 0 || store.running
                                        || !store.persistenceAvailable
                                        || (plan.status.canPublish && selection.isEmpty))
                        }
                    }
                }
                if let plan {
                    if let incoming = plan.incoming {
                        Text(
                            "\(incoming.collections) collections · \(incoming.requests) requests · \(incoming.environments) environments"
                        )
                        Text(incoming.requestNames.prefix(12).joined(separator: " · ")).lineLimit(3)
                            .textSelection(.enabled)
                        Text(plan.linkImpact)
                    } else if plan.status.canPublish {
                        Text(
                            "\(plan.outboundCount) requests · \(selection.collections.count) collections · \(selection.environments.count) environments"
                        )
                    } else if plan.status == .missing {
                        Text(
                            "Wait for the provider, choose another folder or unlink before recreating the file."
                        )
                    }
                }
                if !message.isEmpty { Text(message).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
        .disabled(busy || !store.canEdit || !store.allowsLocalSpaces)
        .onAppear { load() }
        .onChange(of: selection) { _, _ in
            plan = nil
            preview = ""
        }
        .sheet(isPresented: $showPreview) {
            VStack(alignment: .leading, spacing: RillSpacing.section) {
                HStack {
                    RillToolHeading(
                        title: "Review JSON", subtitle: "Check the transfer for private data.",
                        icon: "curlybraces")
                    Spacer()
                    Button("Done") { showPreview = false }.keyboardShortcut(.cancelAction)
                }
                RillScrollView {
                    Text(verbatim: preview).font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RillSpacing.section)
                }.rillToolPanel()
            }.padding(RillSpacing.sheet).frame(width: 740, height: 530).rillToolControls()
        }
    }
    private func load() {
        folder = store.linkedFolder?.folder
        selection = store.linkedFolder?.selection ?? FolderSelection()
        let allowed = FolderSelection(store.workspace)
        selection.collections.formIntersection(allowed.collections)
        selection.environments.formIntersection(allowed.environments)
        plan = nil
        preview = ""
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load()
        folder = url
        message = ""
    }
    private func check() {
        guard let folder else { return }
        let workspace = store.workspace
        let generation = store.syncGeneration
        let chosen = selection
        let link = store.linkedFolder
        plan = nil
        preview = ""
        message = ""
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached {
                    let inspected = try WorkspaceFolderSync(
                        workspace: workspace, folder: folder, selection: chosen, link: link)
                    return (inspected, try inspected.review())
                }.value
                guard generation == store.syncGeneration else { throw FolderSyncError.conflict }
                if result.0.status.invalidatesReview { store.invalidateTransferReviews() }
                reviewedGeneration = store.syncGeneration
                self.folder = result.0.folder
                plan = result.0
                preview = result.1
            } catch { message = error.localizedDescription }
        }
    }
    private func actionTitle(_ plan: WorkspaceFolderSync) -> String {
        if plan.status.canPublish { return "Publish selection…" }
        return plan.keepsBoth ? "Import alongside local…" : "Apply folder changes…"
    }
    private func confirm(_ plan: WorkspaceFolderSync) {
        let detail: String
        if plan.status.canPublish {
            detail =
                "Writes the entire selection to Rill Sync.json in \(plan.folder.path). This replaces any previous selection there after saving a local backup. Ordinary fields and bodies can contain private data."
        } else {
            detail =
                (plan.keepsBoth
                    ? "Keeps all local items."
                    : "Replaces the previously linked collections and environments after a local backup.")
                + " Imported requests get fresh identities. Inspect URLs and variables before sending. No request runs automatically."
        }
        guard
            confirmRillAction(
                actionTitle(plan), message: detail,
                action: plan.status.canPublish ? "Publish" : "Import", icon: "folder")
        else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                guard reviewedGeneration == store.syncGeneration, selection == plan.selection,
                    folder == plan.folder
                else { throw FolderSyncError.conflict }
                _ = try await store.transfer(plan)
                load()
                message = "Transfer complete. Review status again after any changes."
            } catch {
                if case FolderSyncError.conflict = error { store.invalidateTransferReviews() }
                if case WorkspaceError.conflict = error { store.invalidateTransferReviews() }
                self.plan = nil
                preview = ""
                message = error.localizedDescription
            }
        }
    }
}

struct SyncSelection: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var selection: FolderSelection
    var body: some View {
        RillSection(
            title: "Local selection",
            subtitle: "Check items to publish. A first import creates a new selection.",
            icon: "checklist"
        ) {
            HStack(alignment: .top, spacing: RillSpacing.section) {
                VStack(alignment: .leading) {
                    Text("Collections").font(.headline)
                    ForEach(store.workspace.collections) { item in
                        Toggle(
                            item.name, isOn: contains(item.id, in: $selection.collections))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading) {
                    Text("Shareable environments").font(.headline)
                    ForEach(store.workspace.environments.filter { $0.isLocalOnly == false }) {
                        item in
                        Toggle(
                            item.name, isOn: contains(item.id, in: $selection.environments))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(
                "Rill excludes Keychain data, auth and TLS profiles, hooks, history, local environments, masked variable values and attachments. URLs, ordinary fields and bodies are plain text. Review the JSON for private data."
            ).font(.caption).foregroundStyle(.secondary)
            if !store.persistenceAvailable || store.hasUnsavedChanges || store.dirtyCount > 0 {
                Label("Sync paused · \(store.saveStatus)", systemImage: "pause.circle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func contains(_ id: UUID, in items: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(
            get: { items.wrappedValue.contains(id) },
            set: { enabled in
                if enabled { items.wrappedValue.insert(id) } else { items.wrappedValue.remove(id) }
            })
    }
}
