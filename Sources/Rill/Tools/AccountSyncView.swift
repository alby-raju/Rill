import RillCore
import SwiftUI

struct AccountSyncView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ObservedObject var controller: AccountController
    @ViewState private var server = ""
    @ViewState private var space = "default"
    @ViewState private var token = ""
    @ViewState private var create = false
    @ViewState private var selection = FolderSelection()
    @ViewState private var pendingDeletion: AccountDeletion?
    @ViewState private var confirmTransfer = false

    private struct AccountDeletion: Identifiable {
        let id: UUID
        let destination: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RillToolHeading(
                    title: "Account sync",
                    subtitle: "Optional for this workspace. You can always work offline.",
                    icon: "arrow.triangle.2.circlepath")
                Spacer()
                if controller.busy { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    .disabled(controller.busy || !controller.newKey.isEmpty)
            }
            if controller.requiresUpdate {
                Link(
                    "Sync requires a newer Rill build. View releases",
                    destination: RillUpdates.releases)
            }
            if !controller.status.isEmpty { Text(controller.status).bold().textSelection(.enabled) }
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !controller.newKey.isEmpty {
                        RillSection(
                            title: "Save your account key",
                            subtitle:
                                "Save this key in your password manager now. Anyone with it can access every space on this account. It is shown only once.",
                            icon: "key"
                        ) {
                            Text(verbatim: controller.newKey).monospaced().textSelection(.enabled)
                            Button("I saved my key") { controller.newKey = "" }
                                .buttonStyle(RillButtonStyle(emphasis: .primary))
                        }
                    } else if controller.connected {
                        connected
                    } else {
                        signIn
                    }
                }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(controller.busy || !store.canEdit)
        }
        .padding(RillSpacing.sheet).frame(width: 740, height: 580).rillToolControls()
        .interactiveDismissDisabled(controller.busy || !controller.newKey.isEmpty)
        .onAppear {
            controller.reviewing = true
            selection =
                controller.link?.selection.available(in: store.workspace) ?? FolderSelection()
        }
        .task { await controller.identify() }
        .onDisappear {
            controller.reviewing = false
            controller.invalidate()
            token = ""
        }
        .onChange(of: selection) { _, new in
            if let link = controller.link, new != link.selection && controller.automatic {
                controller.setAutomatic(false)
            }
            if let review = controller.review, review.plan.selection != new {
                controller.invalidate()
            }
        }
        .sheet(item: $pendingDeletion) { account in
            RillDeleteConfirmation(
                title: "Delete the account connected to \(account.destination)?",
                message:
                    "This permanently deletes all remote spaces for the account. Other devices will lose access. Local data stays on each Mac.",
                actionTitle: "Delete remote account"
            ) {
                Task {
                    guard account.id == controller.connectionID,
                        !controller.busy,
                        controller.destination == account.destination, store.canEdit
                    else { return }
                    await controller.disconnect(delete: true)
                    selection = FolderSelection()
                }
            }
        }
        .rillConfirmationDialog(
            "Transfer the reviewed selection?",
            message:
                "Rill backs up replaced data. Review ordinary fields and bodies for secrets before publishing.",
            icon: "arrow.triangle.2.circlepath", isPresented: $confirmTransfer,
            actionTitle: "Transfer"
        ) {
            Task {
                await controller.apply(store)
                selection = controller.link?.selection ?? selection
            }
        }
    }

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 12) {
            RillSegments(
                title: "Account", selection: $create,
                options: [(false, "Sign in"), (true, "Create with invitation")])
            RillSection(
                title: create ? "Create an account" : "Connect a workspace",
                subtitle: create
                    ? "Ask your server operator for an invitation. Save the account key you receive."
                    : "Use the same server, space and account key on each Mac.",
                icon: "person.crop.circle"
            ) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                    GridRow {
                        Text("Server")
                        TextField("https://sync.example.org", text: $server).accessibilityLabel(
                            "Server")
                    }
                    GridRow {
                        Text("Space")
                        TextField("Space name", text: $space).accessibilityLabel(
                            "Remote space name")
                    }
                    GridRow {
                        Text(create ? "Invitation" : "Account key")
                        SecureField(
                            create ? "Invitation from the operator" : "Your private key",
                            text: $token)
                    }
                }
                HStack {
                    Spacer()
                    Button(create ? "Create account" : "Sign in") {
                        Task {
                            await controller.connect(
                                server: server, space: space, token: token, create: create)
                            token = ""
                        }
                    }.buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(
                        token.isEmpty || server.isEmpty || space.isEmpty)
                }
            }
            RillSection(
                title: "What gets shared",
                subtitle: "Signing in saves access in Keychain. You choose what to publish.",
                icon: "lock.shield"
            ) {
                Text(
                    "Choose a server you trust. Its operator can read published URLs, fields and bodies. Local-only environments, credentials in Keychain, drafts, hooks and history stay on this Mac."
                )
                Text("Review the first transfer before enabling automatic sync.").foregroundStyle(
                    .secondary)
            }
        }.onChange(of: create) { _, _ in token = "" }
    }

    @ViewBuilder private var connected: some View {
        HStack(spacing: RillSpacing.controls) {
            Text(controller.destination).lineLimit(1).textSelection(.enabled)
            Spacer()
            Button("Sign out") {
                Task {
                    await controller.disconnect(delete: false)
                    selection = FolderSelection()
                }
            }
            Button("Delete account…", systemImage: "trash", role: .destructive) {
                guard let id = controller.connectionID else { return }
                pendingDeletion = AccountDeletion(id: id, destination: controller.destination)
            }.disabled(controller.destination.isEmpty)
        }
        if let link = controller.link {
            Text("Last transfer \(link.date.formatted())")
            Toggle(
                "Sync saved changes automatically while this workspace is open",
                // Avoid Swift 6.2 IR generation for a converted isolated method reference.
                isOn: Binding(
                    get: { controller.automatic },
                    set: { enabled in controller.setAutomatic(enabled) })
            )
            .disabled(selection != link.selection || controller.destination.isEmpty)
            if selection != link.selection {
                Text(
                    "Automatic sync is paused. Publish or import the reviewed selection to change this link."
                )
            }
            Text(
                "Listens for server changes and checks after local saves. Changes to the linked selection, including future requests and plain text, transfer both ways. Conflicts, private local data and unsaved drafts pause automatic replacement."
            ).font(.caption).foregroundStyle(.secondary)
        }
        SyncSelection(selection: $selection)
        ForEach(store.workspace.requests.filter { $0.collectionID == nil }) { request in
            Toggle(
                "Unfiled · " + request.name,
                isOn: Binding(
                    get: { selection.unfiledIDs?.contains(request.id) == true },
                    set: { enabled in
                        var ids = selection.unfiledIDs ?? []
                        if enabled { ids.insert(request.id) } else { ids.remove(request.id) }
                        selection.unfiledIDs = ids.isEmpty ? nil : ids
                    }))
        }
        HStack(spacing: RillSpacing.controls) {
            Button("Check for changes", systemImage: "arrow.triangle.2.circlepath") {
                Task { await controller.check(store, selection: selection) }
            }
            Button("Show recovery copies") { NSWorkspace.shared.open(store.syncRecovery) }
                .disabled(!FileManager.default.fileExists(atPath: store.syncRecovery.path))
            Spacer()
            if let plan = controller.review?.plan, plan.status.canPublish || plan.status.canImport {
                Button(
                    plan.status.canPublish
                        ? "Publish selection…"
                        : plan.keepsBoth ? "Keep both copies…" : "Apply server changes…"
                ) { confirmTransfer = true }
                .disabled(
                    !store.persistenceAvailable || store.dirtyCount > 0 || store.running
                        || store.hasUnsavedChanges || (plan.status.canPublish && selection.isEmpty))
            }
        }
        if store.dirtyCount != 0 || store.hasUnsavedChanges {
            Text("Save or discard pending edits before syncing.")
        }
        if let plan = controller.review?.plan, plan.status.canImport {
            Text(
                plan.keepsBoth
                    ? "Keeps local items and links a fresh copy of the incoming selection."
                    : "Replaces linked items after making a local backup.")
        }
        if !controller.preview.isEmpty {
            RillSection(title: "Review transfer", subtitle: "", icon: "doc.text.magnifyingglass") {
                Text(verbatim: controller.preview).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }
}
