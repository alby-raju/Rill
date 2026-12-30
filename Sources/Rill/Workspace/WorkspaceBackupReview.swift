import SwiftUI

/// Inspect counts only. Saving a backup must never resolve credentials or render payloads.
struct WorkspaceBackupReview: View {
    @EnvironmentObject private var store: WorkbenchStore
    let finish: (NSApplication.ModalResponse) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RillDialogHeading(
                title: "Create workspace backup",
                detail: "Save a local .rillbackup file to restore later.",
                icon: "archivebox", artwork: .backup, guide: .backup)
            ViewThatFits(in: .vertical) {
                summary
                RillScrollView { summary.padding(.trailing, 10) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            RillToolFooter {
                Button("Include Drafts") { finish(.alertSecondButtonReturn) }
                    .rillControlProbe("dialog.second")
                Button("Workspace Only") { finish(.alertFirstButtonReturn) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("backup.workspace")
                Button("Cancel", role: .cancel) { finish(.cancel) }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.form, scrolling: true, onClose: { finish(.cancel) })
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    metric("Collections", "folder", store.workspace.collections.count)
                    metric("Requests", "arrow.up.right", store.workspace.requests.count)
                    metric("Environments", "square.stack.3d.up", store.workspace.environments.count)
                }
                Divider()
                HStack(spacing: 12) {
                    RillToolIcon(icon: "doc.badge.plus", side: 32, tint: RillPalette.info)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Optional drafts").font(.body.weight(.semibold))
                        Text("Restoring a backup turns included drafts into saved requests.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text("\(store.editor.drafts.count)").font(.body.monospacedDigit().bold())
                        .foregroundStyle(RillPalette.info)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RillPalette.info.opacity(0.10), in: Capsule())
                        .accessibilityLabel("\(store.editor.drafts.count) drafts")
                }
            }
            .padding(16).rillToolPanel()
            RillNotice(
                text:
                    "Rill omits response history, auth passwords and tokens. URLs, headers, bodies, environment values and foreign scripts are saved as entered and may contain sensitive data.",
                icon: "lock.shield")
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func metric(_ name: String, _ icon: String, _ count: Int) -> some View {
        HStack(spacing: 10) {
            RillToolIcon(icon: icon, side: 32, tint: RillPalette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(count)").font(.system(size: 18, weight: .semibold, design: .rounded))
                Text(name).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
