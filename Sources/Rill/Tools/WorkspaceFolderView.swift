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
    @ViewState private var failure: String?
    @ViewState private var preview = ""
    @ViewState private var showPreview = false

    var body: some View {
        RillScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !store.allowsLocalSpaces {
                    RillNotice(
                        text: "Folder sync requires a saved local workspace.",
                        icon: "folder.badge.questionmark")
                }
                RillSection(
                    title: "Sync folder",
                    subtitle:
                        "Choose a dedicated folder on this Mac or in storage you already sync. Rill checks and transfers only when asked. Wait for the other device to finish syncing before continuing.",
                    icon: "folder"
                ) {
                    HStack(spacing: RillSpacing.controls) {
                        Button("Choose folder…", systemImage: "folder") { choose() }
                        Text(folder?.path ?? "No folder selected").lineLimit(1).truncationMode(
                            .middle
                        )
                        .textSelection(.enabled).help(folder?.path ?? "Choose a folder")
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
                        .buttonStyle(RillButtonStyle(emphasis: plan == nil ? .primary : .secondary))
                        .disabled(folder == nil)
                    if busy { ProgressView().controlSize(.small) }
                    if let plan {
                        RillToolStatus(title: plan.status.rawValue, active: plan.status == .current)
                        Spacer()
                        if plan.status.canPublish || plan.status.canImport {
                            Button("Review JSON…") { showPreview = true }
                            Button(actionTitle(plan)) { confirm(plan) }
                                .buttonStyle(RillButtonStyle(emphasis: .primary))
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
                if let failure {
                    ToolProblem(message: failure)
                } else if !message.isEmpty {
                    RillNotice(text: message).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
        .disabled(busy || !store.canEdit || !store.allowsLocalSpaces)
        .onAppear { load() }
        .onChange(of: selection) { _, _ in
            plan = nil
            preview = ""
            failure = nil
        }
        .onChange(of: store.syncGeneration) { _, next in
            guard plan != nil, reviewedGeneration != next, !busy else { return }
            plan = nil
            preview = ""
            showPreview = false
            message = "Workspace changed. Review status again before transferring."
        }
        .sheet(isPresented: $showPreview) {
            VStack(alignment: .leading, spacing: RillSpacing.section) {
                RillToolHeading(
                    title: "Review JSON", subtitle: "Check the transfer for private data.",
                    icon: "curlybraces", guide: .folder)
                RillScrollView {
                    Text(verbatim: preview).font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RillSpacing.section)
                }.rillToolPanel()
                RillToolFooter {
                    Spacer()
                    Button("Close") { showPreview = false }.keyboardShortcut(.cancelAction)
                }
            }.rillDialogFrame(.review, scrolling: true, onClose: { showPreview = false })
        }
    }
    private func load() {
        failure = nil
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
        failure = nil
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
            } catch { failure = error.localizedDescription }
        }
    }
    private func actionTitle(_ plan: WorkspaceFolderSync) -> String {
        if plan.status.canPublish { return "Publish selection…" }
        return plan.keepsBoth ? "Import alongside local…" : "Apply folder changes…"
    }
    private func confirm(_ plan: WorkspaceFolderSync) {
        let owner = NSApp.keyWindow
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
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            guard
                await confirmRillActionAsync(
                    plan.status.canPublish
                        ? "Publish this selection?"
                        : (plan.keepsBoth
                            ? "Import alongside local items?" : "Apply folder changes?"),
                    message: detail,
                    action: plan.status.canPublish ? "Publish Selection" : "Import Selection",
                    icon: "folder", destructive: !plan.status.canPublish && !plan.keepsBoth,
                    in: owner),
                !Task.isCancelled
            else { return }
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
                failure = error.localizedDescription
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
                selectionList(
                    "Collections", items: store.workspace.collections.map { ($0.id, $0.name) },
                    selected: $selection.collections, empty: "No collections in this workspace.")
                Divider()
                selectionList(
                    "Shareable environments",
                    items: store.workspace.environments.filter { $0.isLocalOnly == false }.map {
                        ($0.id, $0.name)
                    }, selected: $selection.environments,
                    empty: "Local-only environments stay on this Mac.")
            }.fixedSize(horizontal: false, vertical: true)
            Text(
                "Rill excludes Keychain data, auth and TLS profiles, hooks, history, local environments, masked variable values and attachments. URLs, ordinary fields and bodies are plain text. Review the JSON for private data."
            ).font(.caption).foregroundStyle(.secondary)
            if !store.persistenceAvailable || store.hasUnsavedChanges || store.dirtyCount > 0 {
                Label("Sync paused · \(store.saveStatus)", systemImage: "pause.circle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func selectionList(
        _ title: String, items: [(id: UUID, name: String)], selected: Binding<Set<UUID>>,
        empty: String
    ) -> some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("\(selected.wrappedValue.count) / \(items.count)").font(
                    .caption.monospacedDigit()
                )
                .foregroundStyle(.secondary)
            }
            if items.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.secondary)
            } else {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(items, id: \.id) { item in
                            Toggle(item.name, isOn: contains(item.id, in: selected)).lineLimit(1)
                                .truncationMode(.middle).help(item.name)
                        }
                    }.padding(.trailing, 10)
                }.frame(height: CGFloat(min(5, items.count)) * 28)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func contains(_ id: UUID, in items: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(
            get: { items.wrappedValue.contains(id) },
            set: { enabled in
                if enabled { items.wrappedValue.insert(id) } else { items.wrappedValue.remove(id) }
            })
    }
}
