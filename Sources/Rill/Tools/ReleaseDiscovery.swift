import RillCore
import SwiftUI

@MainActor final class ReleaseDiscovery: ObservableObject {
    @Published var panel = false
    @Published var syncRequired = false
    var menuTitle: String {
        if syncRequired { return "Update Required for Sync…" }
        return release?.isNewer == true ? "Rill Update Available…" : "Check for Updates…"
    }
    @Published private var lookup: ReleaseLookup = .idle
    var checking: Bool { lookup.checking }
    var release: RillRelease? { lookup.release }
    var canDownload: Bool { lookup.download != nil }
    @Published private(set) var status = ""
    @Published private(set) var staged: SignedUpgrade?
    @Published private(set) var worker: Task<Void, Never>?
    @Published private(set) var installing = false
    @Published private(set) var recoveryID: UUID?
    @Published private(set) var progress: SignedUpgrade.Progress?
    private(set) var restartRequested = false
    private static let expectedKey = "rillExpectedInstalledVersion"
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
                if !checking && worker == nil && staged == nil {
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
        guard enabled, !checking, worker == nil, staged == nil, !quitting else { return }
        RillPreview.preferences.set(Date().timeIntervalSince1970, forKey: "lastRillUpdateAttempt")
        let installing = scheduled && automaticInstall
        await refresh(installing: installing) {
            try await RillUpdates.latest(stableOnly: installing, requireImage: installing)
        }
    }

    private func refresh(installing: Bool, fetch: () async throws -> RillRelease?) async {
        lookup = .checking
        status = ""
        do {
            let update = try await fetch()
            try Task.checkCancellation()
            guard !quitting else {
                lookup = .idle
                return
            }
            lookup = .completed(update)
            if let update {
                status =
                    update.isNewer ? "An update is available" : "Rill is up to date"
                if installing && automaticInstall && automatic {
                    prepareDownload(scheduled: true)
                }
            } else {
                status = "No matching published release found."
            }
        } catch {
            lookup = .idle
            if !Task.isCancelled {
                status = "Could not check GitHub releases. Try again or open the project page."
            }
        }
    }

    #if DEBUG
        /// Exercise the real refresh transitions with an offline result and a failed retry.
        static func preview(_ state: String) async throws -> ReleaseDiscovery {
            let model = ReleaseDiscovery()
            guard RillPreview.capturing, !model.enabled, !model.canUpgrade else {
                throw RillPreview.fail("Update preview must be isolated")
            }
            let data = Data(
                #"[{"tag_name":"v1.0.0","draft":false,"prerelease":false}]"#.utf8)
            await model.refresh(installing: false) { try RillUpdates.parse(data) }
            guard model.release != nil, !model.checking else {
                throw RillPreview.fail("Missing offline release")
            }
            var retired = false
            await model.refresh(installing: false) {
                retired = model.checking && model.release == nil && !model.canDownload
                throw URLError(.notConnectedToInternet)
            }
            guard retired, !model.checking, model.release == nil, !model.canDownload,
                model.worker == nil, !model.status.isEmpty
            else { throw RillPreview.fail("Failed check retained a previous release") }
            switch state {
            case "updates-checking": model.lookup = .checking
            case "updates-download":
                model.progress = .downloading(received: 12_500_000, total: 50_000_000)
            case "updates-current":
                await model.refresh(installing: false) { try RillUpdates.parse(data) }
            default: break
            }
            print("RILL_UPDATE_RETRY_OK \(state)")
            return model
        }
    #endif

    func prepareDownload(scheduled: Bool = false) {
        guard let release = lookup.download else { return }
        prepare(release: release, scheduled: scheduled)
    }

    func prepareRecovery() {
        guard recoveryID != nil else { return }
        prepare(release: nil, scheduled: false)
    }

    private func prepare(release: RillRelease?, scheduled: Bool) {
        guard canUpgrade, !checking, !quitting, worker == nil, staged == nil else { return }
        fromSchedule = scheduled
        progress = nil
        status = release == nil ? "Verifying the previous app…" : "Preparing \(release?.tag ?? "")…"
        worker = Task {
            defer {
                worker = nil
                progress = nil
            }
            do {
                let transaction: SignedUpgrade
                if let release {
                    let (events, continuation) = AsyncStream<SignedUpgrade.Progress>.makeStream(
                        bufferingPolicy: .bufferingNewest(1))
                    let observer = Task { @MainActor in
                        for await step in events {
                            if Task.isCancelled { return }
                            progress = step
                        }
                    }
                    defer {
                        continuation.finish()
                        observer.cancel()
                    }
                    transaction = try await SignedUpgrade.stage(release) { step in
                        continuation.yield(step)
                    }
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
                status = "Verified. Rill \(transaction.version) is ready to install."
            } catch {
                if Task.isCancelled {
                    status = "Canceled."
                } else if case .downloading = progress {
                    status =
                        "Download failed or incomplete. Check the connection and retry. Your app is unchanged."
                } else {
                    status =
                        "Could not verify the update. Retry or use View releases. Your app is unchanged."
                }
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
    func requestRestart() {
        guard staged != nil, worker == nil, !quitting, canUpgrade else { return }
        restartRequested = true
        NSApp.terminate(nil)
    }

    func cancelRestart() {
        restartRequested = false
    }

    func confirmInstallation() async {
        guard enabled, canUpgrade,
            let expected = RillPreview.preferences.string(forKey: Self.expectedKey)
        else { return }
        RillPreview.preferences.removeObject(forKey: Self.expectedKey)
        if expected == RillVersion.number {
            await showRillNotice(
                "Update complete", message: "Rill \(RillVersion.number) is installed.")
        } else {
            await showRillNotice(
                "Check the installed version",
                message:
                    "This copy is Rill \(RillVersion.number). Open Check for Updates to review recovery options."
            )
        }
    }

    func finishAtCleanQuit() async -> Bool {
        quitting = true
        worker?.cancel()
        await worker?.value
        guard let transaction = staged, canUpgrade else { return true }
        installing = true
        defer {
            installing = false
            restartRequested = false
        }
        do {
            try await transaction.installAtQuit()
        } catch {
            quitting = false
            status =
                "Installation failed. Retry or cancel the switch and check the recovery folder."
            await showRillNotice(
                "Couldn’t switch versions",
                message: error.localizedDescription + "\n" + transaction.backupFolder.path)
            return false
        }
        staged = nil
        RillPreview.preferences.set(transaction.backupID.uuidString, forKey: Self.recoveryKey)
        RillPreview.preferences.set(transaction.version, forKey: Self.expectedKey)
        if transaction.backupID == recoveryID { automaticInstall = false }
        if restartRequested {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            do {
                _ = try await NSWorkspace.shared.openApplication(
                    at: Bundle.main.bundleURL, configuration: config)
            } catch {
                await showRillNotice(
                    "Update installed",
                    message:
                        "Rill couldn’t reopen automatically. Open Rill in Applications after this copy quits."
                )
            }
        }
        return true
    }

}
