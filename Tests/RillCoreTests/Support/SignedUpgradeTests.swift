import Foundation
import XCTest

@testable import RillCore

/// Pure release metadata and local directory exchanges only. No app is launched, mounted,
/// downloaded, signed or installed and all fixture files contain only data markers.
final class SignedUpgradeTests: XCTestCase, @unchecked Sendable {
    private func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    private func release(
        immutable: Bool = true, host: String = "github.com", architecture: String = "arm64",
        newerMissingImage: Bool = false, automatic: Bool = false,
        digest: String = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    )
        throws -> RillRelease
    {
        let name = "Rill-2.1.6-\(architecture).dmg"
        let entry: [String: Any] = [
            "tag_name": "v2.1.6", "prerelease": false, "draft": false, "immutable": immutable,
            "assets": [
                [
                    "name": name, "state": "uploaded", "size": 3, "digest": "sha256:" + digest,
                    "browser_download_url":
                        "https://\(host)/alby-raju/Rill/releases/download/v2.1.6/\(name)",
                ]
            ],
        ]
        var entries = [entry]
        if newerMissingImage {
            entries.append(["tag_name": "v2.2.0", "draft": false, "prerelease": false])
        }
        return try XCTUnwrap(
            RillUpdates.parse(
                JSONSerialization.data(withJSONObject: entries), requireImage: automatic))
    }
    func testDiscoveryUsesInstalledChannelAndFindsInstallableReleaseBehindMissingImage() throws {
        let stable = "v" + RillVersion.number
        XCTAssertEqual(RillUpdates.installedTag(stable), stable)
        XCTAssertEqual(RillUpdates.installedTag(stable + "-dev.42"), stable + "-dev.42")
        for invalid in ["v9.9.9", stable + "-dev.0", stable + "/test"] {
            XCTAssertEqual(RillUpdates.installedTag(invalid), RillUpdates.installedTag(nil))
        }
        XCTAssertEqual(try release(newerMissingImage: true).tag, "v2.2.0")
        XCTAssertEqual(try release(newerMissingImage: true, automatic: true).tag, "v2.1.6")
        XCTAssertNil(
            try RillUpdates.parse(
                Data(
                    #"[{"tag_name":"v2.1.6","draft":false,"prerelease":false,"immutable":false}]"#
                        .utf8), requireImage: true))
    }

    func testOnlyCurrentCompletedLookupCanSupplyDownload() throws {
        var lookup = ReleaseLookup.completed(try release())
        XCTAssertEqual(lookup.download?.tag, "v2.1.6")
        lookup = .checking
        XCTAssertTrue(lookup.checking)
        XCTAssertNil(lookup.release)
        XCTAssertNil(lookup.download)
        lookup = .idle
        XCTAssertNil(lookup.release)
        XCTAssertNil(lookup.download)
        lookup = .completed(try release(immutable: false))
        XCTAssertNotNil(lookup.release)
        XCTAssertNil(lookup.download)
        lookup = .completed(try release(automatic: true))
        XCTAssertEqual(lookup.download?.tag, "v2.1.6")
    }

    func testImmutableArchSpecificMetadataAndExactArtifactHash() throws {
        XCTAssertFalse(SignedUpgrade.canOffer)
        XCTAssertFalse(try release(immutable: false).hasSignedImageCandidate)
        XCTAssertFalse(try release(architecture: "other").hasSignedImageCandidate)
        XCTAssertEqual(try release().image?.url.lastPathComponent, "Rill-2.1.6-arm64.dmg")
        XCTAssertFalse(try release(host: "github.com.example.test").hasSignedImageCandidate)
        XCTAssertFalse(try release(digest: "garbage").hasSignedImageCandidate)
        let image = try XCTUnwrap(release().image)
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("marker")
        try Data("abc".utf8).write(to: file)
        XCTAssertNoThrow(try image.verifyFile(file))
        try Data("abd".utf8).write(to: file)
        XCTAssertThrowsError(try image.verifyFile(file))
        try Data("abcd".utf8).write(to: file)
        XCTAssertThrowsError(try image.verifyFile(file))
    }
    func testRedirectPolicyConstrainsSchemeHostAndPath() throws {
        let cdn = "release-assets.githubusercontent.com"
        let path = "/github-production-release-asset/1/2"
        XCTAssertTrue(
            SignedReleaseImage.allowedRedirect(
                try XCTUnwrap(URL(string: "https://\(cdn)\(path)?key=demo"))))
        for target in [
            "http://\(cdn)\(path)", "https://\(cdn).example.test\(path)",
            "https://\(cdn)/other", "https://someone@\(cdn)\(path)",
            "https://\(cdn):8443\(path)", "https://\(cdn)\(path)#bad",
        ] {
            XCTAssertFalse(SignedReleaseImage.allowedRedirect(try XCTUnwrap(URL(string: target))))
        }
    }
    func testAtomicSwitchRetainsBothCopiesAndRestoresOnVerificationFailure() async throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let current = root.appendingPathComponent("original")
        let candidate = root.appendingPathComponent("prepared")
        for url in [current, candidate] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            try Data(url.lastPathComponent.utf8).write(to: url.appendingPathComponent("marker"))
        }
        func content(_ path: URL) throws -> String {
            try String(contentsOf: path.appendingPathComponent("marker"), encoding: .utf8)
        }
        let initial = try UpgradeExchange(current: current, candidate: candidate)
        do {
            try await initial.exchange { _ in throw UpgradeError.untrusted }
            XCTFail("Expected rollback")
        } catch UpgradeError.untrusted {}
        XCTAssertEqual(try content(current), "original")
        XCTAssertEqual(try content(candidate), "prepared")
        try await initial.exchange { _ in }
        XCTAssertEqual(try content(current), "prepared")
        XCTAssertEqual(try content(candidate), "original")
        do {
            try await initial.exchange { _ in }
            XCTFail("The prior exchange should be stale")
        } catch UpgradeError.changed {}
        let rollback = try UpgradeExchange(current: current, candidate: candidate)
        try await rollback.exchange { _ in }
        XCTAssertEqual(try content(current), "original")
        XCTAssertEqual(try content(candidate), "prepared")
    }
    func testRejectsLinkedAndReplacedDirectories() async throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let current = root.appendingPathComponent("original")
        let candidate = root.appendingPathComponent("prepared")
        let link = root.appendingPathComponent("linked")
        for url in [current, candidate] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: candidate)
        XCTAssertThrowsError(try UpgradeExchange(current: current, candidate: link))
        let staged = try UpgradeExchange(current: current, candidate: candidate)
        try FileManager.default.moveItem(at: candidate, to: root.appendingPathComponent("old"))
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false)
        do {
            try await staged.exchange { _ in }
            XCTFail("Replaced candidate was accepted")
        } catch UpgradeError.changed {}
    }
}
