import RillCore
import SwiftUI

@MainActor final class ReleaseDiscovery: ObservableObject {
    @Published var panel = false
    @Published var syncRequired = false
    var menuTitle: String {
        if syncRequired { return "Update Required for Sync…" }
        return release?.isNewer == true ? "Rill Update Available…" : "Check for Updates…"
    }
    @Published private(set) var checking = false
    @Published private(set) var status = ""
    @Published private(set) var release: RillRelease?
    @Published private(set) var staged: SignedUpgrade?
    @Published private(set) var worker: Task<Void, Never>?
    @Published private(set) var installing = false
    @Published private(set) var recoveryID: UUID?
    private var quitting = false
    private var fromSchedule = false
    private static let recoveryKey = "rillRecoveryDirectory"
    let canUpgrade: Bool

    @Published var automatic: Bool {
        didSet {
            RillPreview.preferences.set(automatic, forKey: "checkForRillUpdates")
            if !automatic { automaticInstall = false }
        }
    }
    @Published var automaticInstall: Bool {
        didSet {
            RillPreview.preferences.set(automaticInstall, forKey: "installSignedRillUpdates")
            if !automaticInstall && fromSchedule { cancel() }
        }
    }
    init() {
        let preferences = RillPreview.preferences
        canUpgrade =
            !InstallationCheck.enabled && !RillPreview.isRendering && SignedUpgrade.canOffer
        automatic = preferences.bool(forKey: "checkForRillUpdates")
        automaticInstall =
            canUpgrade && preferences.bool(forKey: "checkForRillUpdates")
            && preferences.bool(forKey: "installSignedRillUpdates")
        recoveryID = preferences.string(forKey: Self.recoveryKey).flatMap(UUID.init(uuidString:))
    }

    private var enabled: Bool { !RillPreview.isRendering && !InstallationCheck.enabled }
    /// Throttle across application launches. Neither network path is enabled by default.
    func schedule() async {
        guard enabled, automatic else { return }
        while automatic && !Task.isCancelled && !quitting {
            let last = RillPreview.preferences.double(forKey: "lastRillUpdateAttempt")
            let delay = last + 86_400 - Date().timeIntervalSince1970
            if delay <= 0 || delay > 86_400 {
                if !checking && worker == nil {
                    await check(scheduled: true)
                } else {
                    try? await Task.sleep(for: .seconds(5))
                }
            } else {
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func check(scheduled: Bool = false) async {
        guard enabled, !checking, worker == nil, !quitting else { return }
        checking = true
        defer { checking = false }
        RillPreview.preferences.set(Date().timeIntervalSince1970, forKey: "lastRillUpdateAttempt")
        do {
            let installing = scheduled && automaticInstall
            let update = try await RillUpdates.latest(
                stableOnly: installing, requireImage: installing)
            try Task.checkCancellation()
            release = update
            if let update {
                status =
                    update.isNewer ? "A newer release is available." : "No newer version found."
                if installing && automaticInstall && automatic && update.isNewer
                    && update.hasSignedImageCandidate
                {
                    prepare(release: update, scheduled: true)
                }
            } else {
                status = "No matching published release found."
            }
        } catch {
            if !Task.isCancelled {
                status = "Could not check GitHub releases. Try again or open the project page."
            }
        }
    }

    func prepare(release: RillRelease? = nil, scheduled: Bool = false) {
        guard canUpgrade, !quitting, worker == nil, staged == nil else { return }
        fromSchedule = scheduled
        status =
            release == nil
            ? "Verifying the previous app…" : "Downloading and verifying the signed build…"
        worker = Task {
            defer { worker = nil }
            do {
                let transaction: SignedUpgrade
                if let release {
                    transaction = try await SignedUpgrade.stage(release)
                } else if let recoveryID {
                    transaction = try await SignedUpgrade.recovery(recoveryID)
                } else {
                    return
                }
                if Task.isCancelled || quitting {
                    try await Task.detached { try transaction.discardPendingUpgrade() }.value
                    return
                }
                staged = transaction
                status = "Verified. The switch will take place at the next clean quit."
            } catch {
                status =
                    Task.isCancelled
                    ? "Canceled." : "Verification failed. Your installed copy is unchanged."
            }
        }
    }
    func cancel() {
        guard !installing else { return }
        if let worker {
            worker.cancel()
            return
        }
        guard let original = staged else { return }
        staged = nil
        worker = Task {
            defer { worker = nil }
            do {
                try await Task.detached { try original.discardPendingUpgrade() }.value
                status = "Canceled. The installed app is unchanged."
            } catch { status = "Canceled. The staging directory was preserved." }
        }
    }
    func finishAtCleanQuit() async {
        quitting = true
        worker?.cancel()
        await worker?.value
        guard let transaction = staged, canUpgrade else { return }
        installing = true
        defer { installing = false }
        do {
            try await transaction.installAtQuit()
            RillPreview.preferences.set(transaction.backupID.uuidString, forKey: Self.recoveryKey)
            // A user choosing an older version should not be silently upgraded again.
            if transaction.backupID == recoveryID { automaticInstall = false }
        } catch {
            await showRillNotice(
                "Couldn’t switch versions",
                message: error.localizedDescription + "\n" + transaction.backupFolder.path)
        }
    }
}

struct RillUpdateView: View {
    @ObservedObject var discovery: ReleaseDiscovery
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var confirmRecovery = false
    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "Rill updates",
                subtitle: "Installed \(RillUpdates.currentTag) · build \(RillVersion.build)",
                icon: "arrow.triangle.2.circlepath")
            RillScrollView {
                VStack(alignment: .leading, spacing: RillSpacing.controls) {
                    if discovery.syncRequired {
                        Label(
                            "Your server requires a newer build for sync. You can continue working locally.",
                            systemImage: "arrow.down.circle"
                        )
                        .foregroundStyle(.orange)
                    }
                    if RillPreview.isRendering || InstallationCheck.enabled {
                        RillNotice(
                            text: "Update checks and installation are disabled in this preview.",
                            icon: "info.circle")
                    } else if discovery.checking {
                        HStack(spacing: RillSpacing.controls) {
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                            Text("Checking public GitHub releases…").font(.headline)
                        }
                    } else {
                        if !discovery.status.isEmpty {
                            Text(discovery.status).font(.headline).textSelection(.enabled)
                        }
                        if let release = discovery.release {
                            Text(
                                "Latest \(release.isPreview ? "preview" : "release") · \(release.tag)"
                            )
                            .textSelection(.enabled)
                        }
                    }
                    HStack(spacing: RillSpacing.controls) {
                        CopyButton("Copy installed version", systemImage: "doc.on.doc") {
                            MessageClipboard.copy(
                                RillUpdates.currentTag + " (" + RillVersion.build + ")")
                        }

                    }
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
                                "Pending \(transaction.version) · \(transaction.backupFolder.path)"
                            )
                            .font(.caption).textSelection(.enabled)
                            Button("Cancel switch", systemImage: "xmark.circle") {
                                discovery.cancel()
                            }.buttonStyle(RillButtonStyle(emphasis: .secondary))
                        } else if discovery.worker != nil {
                            HStack {
                                ProgressView().controlSize(.small)
                                Spacer()
                                Button("Cancel preparation") { discovery.cancel() }
                            }
                        } else {
                            HStack(spacing: RillSpacing.controls) {
                                if let release = discovery.release,
                                    release.isNewer && release.hasSignedImageCandidate
                                {
                                    Button("Verify and install at quit") {
                                        discovery.prepare(release: release)
                                    }
                                }
                                if discovery.recoveryID != nil {
                                    Button("Restore previous app") { confirmRecovery = true }
                                        .rillConfirmationDialog(
                                            "Switch back at the next clean quit?",
                                            message: "Your workspace will not be rolled back.",
                                            icon: "arrow.uturn.backward",
                                            isPresented: $confirmRecovery,
                                            actionTitle: "Verify previous app"
                                        ) { discovery.prepare() }
                                }
                            }
                        }
                    } else {
                        Text(
                            "Use the project’s release page to review provenance and checksums before installing a matching Mac build. Keep your current app and a workspace backup for rollback. Automatic installation requires a signed build in a writable Applications folder."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
            }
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
        }.rillDialogFrame(.form).disabled(discovery.installing)
    }
}
