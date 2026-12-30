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
                    icon: "arrow.triangle.2.circlepath", artwork: .sync, guide: .sync)
                Spacer()
                if controller.busy {
                    ProgressView().controlSize(.small)
                } else if controller.connected {
                    RillToolStatus(title: "Connected", active: true)
                }
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
                    .disabled(controller.busy || !controller.newKey.isEmpty)
            }
            if controller.requiresUpdate {
                Link(
                    "Sync requires a newer Rill build. View releases",
                    destination: RillUpdates.releases)
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !controller.status.isEmpty {
                        RillNotice(text: controller.status).textSelection(.enabled)
                    }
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
                    await controller.disconnect(delete: true, in: store)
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
                        TextField("https://sync.example.org", text: $server).font(
                            .body.monospaced()
                        ).accessibilityLabel(
                            "Server")
                    }
                    GridRow {
                        Text("Space")
                        TextField("Space name", text: $space).accessibilityLabel(
                            "Remote space name")
                    }
                    GridRow {
                        if create {
                            Text("Invitation")
                        } else {
                            Text("Account key").rillExplain("Account key")
                        }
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
                                server: server, space: space, token: token, create: create,
                                in: store)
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
                    "Choose a server you trust. Its operator can read published URLs, fields and bodies. Local-only environments, Keychain credentials, hooks and history stay on this Mac."
                )
                Text("Review the first transfer before enabling automatic sync.").foregroundStyle(
                    .secondary)
            }
        }.onChange(of: create) { _, _ in token = "" }
    }

    @ViewBuilder private var connected: some View {
        HStack(spacing: RillSpacing.controls) {
            Text(verbatim: controller.destination).font(.body.monospaced()).lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled).help(controller.destination)
            Spacer()
            Button("Sign out") {
                Task {
                    await controller.disconnect(delete: false, in: store)
                    selection = FolderSelection()
                }
            }
            Button("Delete account…", systemImage: "trash", role: .destructive) {
                guard let id = controller.connectionID else { return }
                pendingDeletion = AccountDeletion(id: id, destination: controller.destination)
            }.disabled(controller.destination.isEmpty)
        }
        if let link = controller.link {
            Label("Last transfer \(link.date.formatted())", systemImage: "clock").font(.caption)
                .foregroundStyle(.secondary)
            Toggle(
                "Sync automatically while this workspace is open",
                // Avoid Swift 6.2 IR generation for a converted isolated method reference.
                isOn: Binding(
                    get: { controller.automatic },
                    set: { enabled in controller.setAutomatic(enabled) })
            )
            .disabled(selection != link.selection || controller.destination.isEmpty)
            .rillExplain("Sync automatically while this workspace is open")
            if selection != link.selection {
                Text(
                    "Automatic sync is paused. Publish or import the reviewed selection to change this link."
                )
            }
            Text(
                "Rill checks for server changes and syncs after autosave. Changes to linked items transfer both ways, including new requests in linked collections and any plain text you enter. Conflicts and private local data can pause automatic replacement."
            ).font(.caption).foregroundStyle(.secondary)
        }
        SyncSelection(selection: $selection)
        let unfiled = store.workspace.requests.filter { $0.collectionID == nil }
        if !unfiled.isEmpty {
            RillSection(
                title: "Unfiled requests",
                subtitle: "Choose individual requests to include in the transfer.", icon: "tray"
            ) {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(unfiled) { request in
                            Toggle(
                                request.name,
                                isOn: Binding(
                                    get: { selection.unfiledIDs?.contains(request.id) == true },
                                    set: { enabled in
                                        var ids = selection.unfiledIDs ?? []
                                        if enabled {
                                            ids.insert(request.id)
                                        } else {
                                            ids.remove(request.id)
                                        }
                                        selection.unfiledIDs = ids.isEmpty ? nil : ids
                                    })
                            ).lineLimit(1).help(request.name)
                        }
                    }.padding(.trailing, 10)
                }.frame(height: CGFloat(min(5, unfiled.count)) * 28)
            }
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
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .disabled(
                    !store.persistenceAvailable || store.dirtyCount > 0 || store.running
                        || store.hasUnsavedChanges || (plan.status.canPublish && selection.isEmpty))
            }
        }
        if let plan = controller.review?.plan, plan.status.canImport {
            Text(plan.linkImpact)
        }
        if !controller.preview.isEmpty {
            RillSection(title: "Review transfer", subtitle: "", icon: "doc.text.magnifyingglass") {
                Text(verbatim: controller.preview).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }
}
