import Foundation

public struct RillRelease: Sendable {
    public let tag: String
    public let url: URL
    public let isNewer: Bool
    public let isPreview: Bool
    let image: SignedReleaseImage?
    public var hasSignedImageCandidate: Bool { image != nil }
}

public enum RillUpdates {
    public static let releases = URL(string: "https://github.com/alby-raju/Rill/releases")!
    // Match the most recent published artifact for the bundled development version.
    public static let currentTag = "v\(RillVersion.number)-dev.1"

    public static func latest(stableOnly: Bool = false) async throws -> RillRelease? {
        let url = URL(string: "https://api.github.com/repos/alby-raju/Rill/releases?per_page=30")!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Rill/\(RillVersion.number)", forHTTPHeaderField: "User-Agent")
        let data = try await IsolatedService.read(request, limit: 2 * 1024 * 1024)
        return try parse(data, stableOnly: stableOnly)
    }

    private struct Entry: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let immutable: Bool?
        let assets: [SignedReleaseImage.Metadata]?
    }

    private static func version(_ tag: String) -> [Int]? {
        guard tag.utf8.count <= 50, tag.first == "v" else { return nil }
        let segments = String(tag.dropFirst()).components(separatedBy: "-dev.")
        guard segments.count <= 2 else { return nil }
        let components = segments[0].components(separatedBy: ".")
        guard components.count == 3 else { return nil }
        var numbers = [Int]()
        for string in components + segments.dropFirst() {
            guard let value = Int(string), (0...999_999_999).contains(value),
                String(value) == string
            else { return nil }
            numbers.append(value)
        }
        if segments.count == 1 { numbers.append(Int.max) }
        guard numbers[3] > 0 else { return nil }
        return numbers
    }

    /// Reconstruct links from a strict version grammar and the known repository. A remote
    /// title, URL, asset name or release description may never become an executable instruction.
    static func parse(_ data: Data, installed: String = currentTag, stableOnly: Bool = false) throws
        -> RillRelease?
    {
        guard data.count <= 2 * 1024 * 1024, let current = version(installed) else {
            throw WorkflowError.invalidConfiguration
        }
        try WorkspaceFile.checkJSONBounds(data)
        let result = try JSONDecoder().decode([Entry].self, from: data)
        guard result.count <= 100 else { throw WorkflowError.limit }
        var best: [Int]?
        var release: RillRelease?
        for entry in result where !entry.draft && (!stableOnly || !entry.prerelease) {
            guard let number = version(entry.tag_name), entry.prerelease == (number[3] != Int.max),
                best?.lexicographicallyPrecedes(number) ?? true
            else { continue }
            best = number
            release = RillRelease(
                tag: entry.tag_name,
                url: releases.appendingPathComponent("tag").appendingPathComponent(entry.tag_name),
                isNewer: current.lexicographicallyPrecedes(number), isPreview: entry.prerelease,
                image: entry.immutable == true && !entry.prerelease
                    ? SignedReleaseImage.candidate(tag: entry.tag_name, assets: entry.assets ?? [])
                    : nil)
        }
        return release
    }
}

/// Separate from workspace traffic. Never reuse cookies, URL credentials, redirects, a
/// selected proxy profile, user headers or an insecure trust policy.
final class IsolatedService: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    static func read(_ request: URLRequest, limit: Int, loopbackOnly: Bool = false) async throws
        -> Data
    {
        try Task.checkCancellation()
        let config = HTTPClientConfiguration.make()
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = request.timeoutInterval
        config.httpCookieStorage = nil
        if loopbackOnly {
            config.connectionProxyDictionary = [
                "HTTPEnable": false, "HTTPSEnable": false, "SOCKSEnable": false,
                "ProxyAutoConfigEnable": false, "ProxyAutoDiscoveryEnable": false,
            ]
        }
        let session = URLSession(
            configuration: config, delegate: IsolatedService(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse,
            response.url == request.url, response.statusCode == 200,
            response.expectedContentLength <= limit
        else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            if data.count % 4096 == 0 { try Task.checkCancellation() }
            guard data.count < limit else { throw WorkflowError.limit }
            data.append(byte)
        }
        return data
    }
}
