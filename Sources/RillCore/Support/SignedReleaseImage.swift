import CryptoKit
import Foundation

struct SignedReleaseImage: Sendable {
    struct Metadata: Decodable {
        let name: String
        let browser_download_url: String
        let state: String
        let size: Int
        let digest: String?
    }
    let url: URL
    let bytes: Int
    let sha256: String
    let version: String

    /// Only called for a canonical stable version from an immutable release.
    static func candidate(tag: String, assets: [Metadata]) -> Self? {
        let version = String(tag.dropFirst())
        let name = "Rill-\(version)-arm64.dmg"
        let matches = assets.filter { $0.name == name && $0.state == "uploaded" }
        guard matches.count == 1, let asset = matches.first,
            (1...(512 * 1024 * 1024)).contains(asset.size),
            let digest = asset.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71,
            digest.dropFirst(7).utf8.allSatisfy({
                (48...57).contains($0) || (97...102).contains($0)
            })
        else { return nil }
        let url = RillUpdates.releases.appendingPathComponent("download")
            .appendingPathComponent(tag).appendingPathComponent(name)
        guard asset.browser_download_url == url.absoluteString else { return nil }
        return Self(
            url: url, bytes: asset.size, sha256: String(digest.dropFirst(7)), version: version)
    }

    static func allowedRedirect(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        return parts.scheme == "https"
            && parts.percentEncodedHost == "release-assets.githubusercontent.com"
            && parts.user == nil && parts.password == nil && parts.port == nil
            && parts.fragment == nil
            && parts.percentEncodedPath.hasPrefix("/github-production-release-asset/")
    }

    func verifyFile(_ file: URL) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hash = SHA256()
        var count = 0
        while let data = try input.read(upToCount: 128 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            count += data.count
            guard count <= bytes else { throw UpgradeError.untrusted }
            hash.update(data: data)
        }
        guard count == bytes, hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256
        else { throw UpgradeError.untrusted }
    }

    func download(
        to path: URL,
        progress: @escaping @Sendable (SignedUpgrade.Progress) -> Void
    ) async throws {
        try Task.checkCancellation()
        let config = HTTPClientConfiguration.make()
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 300
        let delegate = ImageTransfer(source: url, limit: bytes, progress: progress)
        progress(.downloading(received: 0, total: Int64(bytes)))
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (file, response) = try await session.download(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
            let received = http.url, received == url || Self.allowedRedirect(received)
        else { throw UpgradeError.untrusted }
        try FileManager.default.moveItem(at: file, to: path)
        guard try path.resourceValues(forKeys: [.fileSizeKey]).fileSize == bytes else {
            throw UpgradeError.untrusted
        }
        progress(.verifying)
        try verifyFile(path)
    }
}

private final class ImageTransfer: NSObject, URLSessionDownloadDelegate, Sendable {
    let source: URL
    let limit: Int
    let progress: @Sendable (SignedUpgrade.Progress) -> Void
    init(source: URL, limit: Int, progress: @escaping @Sendable (SignedUpgrade.Progress) -> Void) {
        self.progress = progress
        self.source = source
        self.limit = limit
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard response.url == source, let next = request.url,
            SignedReleaseImage.allowedRedirect(next)
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesWritten <= limit, totalBytesExpectedToWrite <= limit else {
            downloadTask.cancel()
            return
        }
        // Immutable asset metadata supplies an exact size even for a chunked response.
        progress(.downloading(received: totalBytesWritten, total: Int64(limit)))
    }
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {}
}
