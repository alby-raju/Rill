import Darwin
import Foundation
import Security

enum UpgradeError: LocalizedError {
    case unsupported, untrusted, unsafeLocation, changed, recovery
    var errorDescription: String? {
        switch self {
        case .unsupported:
            "Automatic upgrades require the signed Rill app in a writable Applications folder."
        case .untrusted:
            "The image or app failed integrity, publisher, notarization or version checks."
        case .unsafeLocation: "A safe local staging folder is unavailable."
        case .changed: "The installation changed. Recheck the release before upgrading."
        case .recovery:
            "Automatic rollback failed. Recover the previous copy from the displayed backup folder."
        }
    }
}

/// Keep both directory entries throughout the operation. A failed post-swap check immediately
/// restores the old entry without launching either app or overwriting a backup.
struct UpgradeExchange: Sendable {
    struct Identity: Sendable, Equatable {
        let device: dev_t
        let inode: ino_t
        init(_ directory: URL) throws {
            var info = stat()
            guard lstat(directory.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
                info.st_uid == geteuid()
            else { throw UpgradeError.unsafeLocation }
            device = info.st_dev
            inode = info.st_ino
        }
    }
    let current: URL
    let candidate: URL
    let previous: Identity
    let next: Identity

    init(current: URL, candidate: URL) throws {
        previous = try Identity(current)
        next = try Identity(candidate)
        guard previous.device == next.device, previous != next else {
            throw UpgradeError.unsafeLocation
        }
        self.current = current
        self.candidate = candidate
    }

    func exchange(verify: @Sendable (URL) async throws -> Void) async throws {
        try Task.checkCancellation()
        guard try Identity(current) == previous, try Identity(candidate) == next else {
            throw UpgradeError.changed
        }
        guard renamex_np(current.path, candidate.path, UInt32(RENAME_SWAP)) == 0 else {
            throw UpgradeError.unsafeLocation
        }
        do {
            guard try Identity(current) == next, try Identity(candidate) == previous else {
                throw UpgradeError.changed
            }
            try await verify(current)
        } catch {
            guard (try? Identity(current)) == next, (try? Identity(candidate)) == previous,
                renamex_np(current.path, candidate.path, UInt32(RENAME_SWAP)) == 0
            else {
                throw UpgradeError.recovery
            }
            throw error
        }
    }
}

/// Only the running, signed app can construct this transaction. Paths from release JSON or
/// user defaults cannot name an arbitrary installation target, executable or recovery copy.
public struct SignedUpgrade: Sendable {
    public let backupID: UUID
    public let version: String
    public var backupFolder: URL { transaction.candidate.deletingLastPathComponent() }
    private let transaction: UpgradeExchange
    private let team: String
    private let recoveryCopy: Bool
    private static let identifier = "app.rill.workbench"

    private static func installation() throws -> (URL, String) {
        let bundle = Bundle.main.bundleURL.standardizedFileURL
        let applications = [
            "/Applications",
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications").path,
        ]
        guard Bundle.main.bundleIdentifier == identifier, bundle.lastPathComponent == "Rill.app",
            bundle.resolvingSymlinksInPath().path == bundle.path,
            applications.contains(bundle.deletingLastPathComponent().path),
            FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
        else { throw UpgradeError.unsupported }
        _ = try UpgradeExchange.Identity(bundle)
        var code: SecCode?
        var fixed: SecStaticCode?
        var dictionary: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed,
            SecCodeCopySigningInformation(
                fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &dictionary)
                == errSecSuccess,
            let values = dictionary as? [String: Any],
            let team = values[kSecCodeInfoTeamIdentifier as String] as? String,
            team.utf8.count == 10,
            team.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) })
        else { throw UpgradeError.unsupported }
        return (bundle, team)
    }
    public static var canOffer: Bool { (try? installation()) != nil }

    private static func run(_ command: String, _ args: [String]) async throws {
        let result = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: command), arguments: args, timeout: 90)
        guard result.status == 0 else { throw UpgradeError.untrusted }
    }

    private static func verify(_ url: URL, team: String, image: Bool = false) async throws {
        var requirement =
            "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
            + "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists "
            + "and certificate leaf[subject.OU] = \"\(team)\""
        if !image { requirement += " and identifier \"\(identifier)\"" }
        try await run(
            "/usr/bin/codesign",
            [
                "--verify", "--strict", "--all-architectures",
                "--check-notarization", "-R=" + requirement, url.path,
            ])
        if !image {
            try await run(
                "/usr/bin/codesign",
                ["--verify", "--strict", "--deep", "--all-architectures", url.path])
        }
        let options =
            image
            ? ["--type", "open", "--context", "context:primary-signature"] : ["--type", "execute"]
        try await run("/usr/sbin/spctl", ["--assess"] + options + [url.path])
    }

    private static func appVersion(_ url: URL) throws -> String {
        let data = try BoundedFileInput.read(
            url.appendingPathComponent("Contents/Info.plist"), limit: 1024 * 1024)
        guard
            let info = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
            info["CFBundleIdentifier"] as? String == identifier,
            info["CFBundleExecutable"] as? String == "Rill",
            let version = info["CFBundleShortVersionString"] as? String,
            version.utf8.count <= 32,
            version.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) })
        else { throw UpgradeError.untrusted }
        return version
    }

    private static func staging(_ app: URL, id: UUID) -> URL {
        app.deletingLastPathComponent().appendingPathComponent(
            ".Rill-Recovery-" + id.uuidString, isDirectory: true)
    }
    private static func validateFolder(_ folder: URL) throws {
        var data = stat()
        guard lstat(folder.path, &data) == 0, (data.st_mode & S_IFMT) == S_IFDIR,
            data.st_uid == geteuid(), data.st_mode & 0o077 == 0,
            folder.resolvingSymlinksInPath().path == folder.path
        else { throw UpgradeError.unsafeLocation }
    }

    public enum Progress: Sendable, Equatable {
        case downloading(received: Int64, total: Int64)
        case verifying
    }

    public static func stage(
        _ release: RillRelease,
        progress: @escaping @Sendable (Progress) -> Void = { _ in }
    ) async throws -> SignedUpgrade {
        let (current, team) = try installation()
        guard release.isNewer, !release.isPreview, let image = release.image,
            image.version.compare(RillVersion.number, options: .numeric) != .orderedAscending,
            try appVersion(current) == RillVersion.number
        else { throw UpgradeError.unsupported }
        try await verify(current, team: team)
        let id = UUID()
        let folder = staging(current, id: id)
        guard mkdir(folder.path, 0o700) == 0 else { throw UpgradeError.unsafeLocation }
        try validateFolder(folder)
        let mount = folder.appendingPathComponent("volume", isDirectory: true)
        let dmg = folder.appendingPathComponent("release.dmg")
        let target = folder.appendingPathComponent("Rill.app", isDirectory: true)
        var preserve = false
        var attached = false
        defer {
            // Never remove the contents of a mount when detach failed or was interrupted.
            if !preserve && !attached && (try? validateFolder(folder)) != nil {
                try? FileManager.default.removeItem(at: folder)
            }
        }
        try await image.download(to: dmg, progress: progress)
        try await verify(dmg, team: team, image: true)
        try await run("/usr/bin/hdiutil", ["verify", "-quiet", dmg.path])
        attached = true
        do {
            try await run(
                "/usr/bin/hdiutil",
                [
                    "attach", "-quiet", "-readonly", "-nobrowse",
                    "-noautoopen", "-mountpoint", mount.path, dmg.path,
                ])
            let app = mount.appendingPathComponent("Rill.app", isDirectory: true)
            guard app.resolvingSymlinksInPath().path == app.path else {
                throw UpgradeError.unsafeLocation
            }
            try await verify(app, team: team)
            try await run("/usr/bin/ditto", [app.path, target.path])
            try await run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path])
            attached = false
        } catch {
            let detached: Void? = await Task.detached {
                try? await run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path])
            }.value
            attached = detached == nil
            throw error
        }
        try FileManager.default.removeItem(at: dmg)
        let transaction = try UpgradeExchange(current: current, candidate: target)
        try await verify(target, team: team)
        guard try appVersion(target) == image.version else { throw UpgradeError.untrusted }
        guard Bundle(url: target)?.executableArchitectures == [NSNumber(value: CPU_TYPE_ARM64)]
        else { throw UpgradeError.untrusted }
        try Task.checkCancellation()
        preserve = true
        return Self(
            backupID: id, version: image.version, transaction: transaction, team: team,
            recoveryCopy: false)
    }

    public static func recovery(_ id: UUID) async throws -> SignedUpgrade {
        let (current, team) = try installation()
        let folder = staging(current, id: id)
        try validateFolder(folder)
        let app = folder.appendingPathComponent("Rill.app", isDirectory: true)
        let transaction = try UpgradeExchange(current: current, candidate: app)
        try await verify(app, team: team)
        return Self(
            backupID: id, version: try appVersion(app), transaction: transaction, team: team,
            recoveryCopy: true)
    }

    public func discardPendingUpgrade() throws {
        guard !recoveryCopy else { return }
        try Self.validateFolder(backupFolder)
        guard try UpgradeExchange.Identity(transaction.current) == transaction.previous,
            try UpgradeExchange.Identity(transaction.candidate) == transaction.next
        else {
            throw UpgradeError.changed
        }
        try FileManager.default.removeItem(at: transaction.candidate)
        _ = rmdir(backupFolder.path)
    }

    /// Called only at a clean quit after editor and workspace state has been flushed.
    public func installAtQuit() async throws {
        let (app, originalTeam) = try Self.installation()
        guard originalTeam == team, app.path == transaction.current.path else {
            throw UpgradeError.changed
        }
        try Self.validateFolder(backupFolder)
        try await Self.verify(app, team: team)
        try await Self.verify(transaction.candidate, team: team)
        guard try Self.appVersion(transaction.candidate) == version else {
            throw UpgradeError.changed
        }
        try await transaction.exchange { installed in
            try await Self.verify(installed, team: team)
            guard try Self.appVersion(installed) == version else { throw UpgradeError.changed }
        }
    }
}
