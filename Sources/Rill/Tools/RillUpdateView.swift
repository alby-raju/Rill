import RillCore
import SwiftUI

struct RillUpdateView: View {
    @ObservedObject var discovery: ReleaseDiscovery
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var confirmRecovery = false
    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack {
                RillToolHeading(
                    title: "Rill updates",
                    subtitle: "Installed \(RillUpdates.currentTag) · build \(RillVersion.build)",
                    icon: "arrow.triangle.2.circlepath")
                CopyButton("Copy installed version", systemImage: "doc.on.doc") {
                    MessageClipboard.copy(RillUpdates.currentTag + " (" + RillVersion.build + ")")
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .padding(.trailing, 40)
            }
            if discovery.syncRequired {
                Label(
                    "Your server requires a newer build for sync. You can continue working locally.",
                    systemImage: "arrow.down.circle"
                )
                .foregroundStyle(.orange)
            }
            updateStatus
                .tint(RillPalette.accent)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(
                    RillPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            settings
            Spacer(minLength: 0)
            RillToolFooter {
                Link(destination: discovery.release?.url ?? RillUpdates.releases) {
                    Label("View releases", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(RillButtonStyle(emphasis: .secondary))
                .help("View releases on GitHub")
                Spacer()
                Button("Check for Updates") {
                    Task { await discovery.check() }
                }
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .disabled(
                    RillPreview.isRendering || InstallationCheck.enabled || discovery.checking
                        || discovery.worker != nil || discovery.staged != nil)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.editor).disabled(discovery.installing)
    }

    @ViewBuilder private var updateStatus: some View {
        if InstallationCheck.enabled
            || (RillPreview.isRendering && !discovery.checking
                && discovery.progress == nil && discovery.status.isEmpty)
        {
            Label(
                "Update checks and installation are disabled in this preview.",
                systemImage: "info.circle")
        } else if discovery.checking {
            activity("Checking for updates…", detail: "Looking for the latest release on GitHub.")
        } else {
            switch discovery.progress {
            case .downloading(let received, let total):
                VStack(spacing: 6) {
                    HStack {
                        Text("Downloading update").font(.headline)
                        Spacer()
                        Text(
                            "\(received.formatted(.byteCount(style: .file))) of \(total.formatted(.byteCount(style: .file))) · \(received * 100 / max(total, 1))%"
                        )
                        .monospacedDigit().font(.callout)
                    }
                    ProgressView(value: Double(received), total: Double(total))
                        .accessibilityLabel("Downloading update")
                }
            case .verifying:
                activity("Verifying update…", detail: "Download complete")
            case nil:
                if discovery.worker != nil {
                    activity(discovery.status)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            discovery.status.isEmpty
                                ? "Ready to check for updates" : discovery.status
                        )
                        .font(.headline)
                        if let release = discovery.release {
                            Text(
                                "Latest \(release.isPreview ? "preview" : "release") · \(release.tag)"
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        }
                    }.textSelection(.enabled)
                }
            }
        }
    }

    private func activity(_ title: String, detail: String? = nil) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
        }.accessibilityElement(children: .combine)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            Toggle("Check automatically once a day", isOn: $discovery.automatic)
                .disabled(RillPreview.isRendering || InstallationCheck.enabled)
            Text(
                "Checks contact GitHub for public release metadata. No workspace or credentials are shared."
            )
            .font(.caption).foregroundStyle(.secondary)
            Divider()
            Label("Install and recover", systemImage: "arrow.down.circle").font(.headline)
            if discovery.canUpgrade {
                Toggle(
                    "Download verified stable upgrades and install at quit",
                    isOn: $discovery.automaticInstall
                ).disabled(!discovery.automatic)
                Text(
                    "Only immutable releases from the same Developer ID qualify. Keep a workspace backup before switching versions. The previous app stays in a recovery folder."
                )
                .font(.caption).foregroundStyle(.secondary)
                if let transaction = discovery.staged {
                    Text(
                        "Install and Restart saves your work and reopens Rill. Install on Quit waits for the next clean quit. Closing this window also leaves installation scheduled."
                    )
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Install and Restart") {
                            dismiss()
                            Task { @MainActor in
                                await Task.yield()
                                discovery.requestRestart()
                            }
                        }.buttonStyle(RillButtonStyle(emphasis: .primary))
                        Button("Install on Quit") { dismiss() }
                        Button("Cancel switch") { discovery.cancel() }
                    }
                    Text("Recovery folder · " + transaction.backupFolder.path)
                        .font(.caption).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled).help(transaction.backupFolder.path)
                } else if discovery.worker != nil {
                    Button("Cancel preparation") { discovery.cancel() }
                } else {
                    HStack(spacing: RillSpacing.controls) {
                        if discovery.canDownload {
                            Button("Download and Verify") { discovery.prepareDownload() }
                        }
                        if discovery.recoveryID != nil && !discovery.checking {
                            Button("Restore previous app") { confirmRecovery = true }
                                .rillConfirmationDialog(
                                    "Switch back at the next clean quit?",
                                    message: "Your workspace will not be rolled back.",
                                    icon: "arrow.uturn.backward",
                                    isPresented: $confirmRecovery,
                                    actionTitle: "Verify previous app"
                                ) { discovery.prepareRecovery() }
                        }
                    }
                }
            } else {
                Text(
                    "Use the project’s release page to review provenance and checksums before installing a matching Mac build. Keep your current app and a workspace backup for rollback. Automatic installation requires a signed build in a writable Applications folder."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
