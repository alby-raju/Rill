import Foundation
import RillIntelligence

/// A short-lived transport for a single inference. No reuse of application HTTP
/// sessions, certificates, credentials, cookies, proxies from workspace settings or caches.
struct ProviderTransport: Sendable {
    static let maximumBytes = 64 * 1024
    private let interceptor: URLProtocol.Type?

    init(interceptor: URLProtocol.Type? = nil) { self.interceptor = interceptor }

    func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 8
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        if let interceptor { config.protocolClasses = [interceptor] }
        return config
    }

    func send(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        guard request.httpMethod == "POST",
            request.url == HostedClient.API.openAI.endpoint
                || request.url == HostedClient.API.gemini.endpoint
        else { throw ProposalFailure.transport }
        let session = URLSession(
            configuration: configuration(), delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse, http.url == request.url
                else { throw ProposalFailure.transport }
                switch http.statusCode {
                case 200: break
                case 401, 403: throw ProposalFailure.authentication
                case 429: throw ProposalFailure.rateLimited
                case 400, 404, 410, 422: throw ProposalFailure.modelUnavailable
                case 408, 504: throw ProposalFailure.timeout
                case 500...599: throw ProposalFailure.unavailable
                default: throw ProposalFailure.response
                }
                guard http.mimeType?.lowercased() == "application/json",
                    http.expectedContentLength <= Self.maximumBytes
                else { throw ProposalFailure.response }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < Self.maximumBytes else { throw ProposalFailure.response }
                    if data.count.isMultiple(of: 1024) { try Task.checkCancellation() }
                    data.append(byte)
                }
                try Task.checkCancellation()
                return data
            } onCancel: {
                session.invalidateAndCancel()
            }
        } catch {
            try Task.checkCancellation()
            if let failure = error as? ProposalFailure { throw failure }
            if (error as? URLError)?.code == .timedOut { throw ProposalFailure.timeout }
            // Network errors, response payloads and request metadata stay out of chat and logs.
            throw ProposalFailure.transport
        }
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
}
