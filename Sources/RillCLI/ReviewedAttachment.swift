import Foundation
import RillCore

/// One terminal-selected file. Stage the approved bytes, never re-open the
/// operator's path from the transport. Use a neutral name on the wire.
struct ReviewedAttachment: Sendable {
    private let reference: UploadFileReference
    private let bytes: Data
    private let slot: String
    private let url: URL
    private static let limit = 8 * 1024 * 1024
    var detail: String { "Upload \(bytes.count) bytes to slot \(slot)." }
    init(slot: String, url: URL) throws {
        self.url = url
        self.slot = slot
        let file = try UploadFileReference.capture(url)
        guard file.byteCount <= Self.limit else { throw UploadError.tooLarge }
        reference = file
        bytes = try BoundedFileInput.read(url, limit: Self.limit)
        try check()
    }
    func check() throws {
        try Task.checkCancellation()
        guard (try? UploadFileReference.capture(url)) == reference,
            (try? BoundedFileInput.read(url, limit: Self.limit)) == bytes
        else { throw ReviewError.changed }
    }
    func withFile<T: Sendable>(_ run: ([String: URL]) async throws -> T) async throws -> T {
        try check()
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: directory) }
        let staged = directory.appendingPathComponent("upload.bin")
        try bytes.write(to: staged, options: .withoutOverwriting)
        try Task.checkCancellation()
        return try await run([slot: staged])
    }
}
