import Foundation
import RillCore
import RillIntelligence

/// A short-lived transport for a single inference. No reuse of application HTTP
/// sessions, certificates, credentials, cookies, proxies from workspace settings or caches.
struct ProviderTransport: Sendable {
    static let maximumBytes = 64 * 1024
    private let interceptor: URLProtocol.Type?

    init(interceptor: URLProtocol.Type? = nil) { self.interceptor = interceptor }

    func configuration(for api: HostedClient.API) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = TimeInterval(api.timeoutSeconds)
        config.timeoutIntervalForResource = TimeInterval(api.timeoutSeconds)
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
        guard request.httpMethod == "POST" else { throw ProposalFailure.transport }
        let api: HostedClient.API
        switch request.url {
        case HostedClient.API.openAI.endpoint: api = .openAI
        case HostedClient.API.gemini.endpoint: api = .gemini
        default: throw ProposalFailure.transport
        }
        let session = URLSession(
            configuration: configuration(for: api), delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse, http.url == request.url
                else { throw ProposalFailure.transport }
                if api == .gemini, http.statusCode == 400 || http.statusCode == 429 {
                    // Read only the small error envelopes for statuses with multiple causes.
                    // Never display arbitrary error text, which can echo private inputs.
                    var data = Data()
                    let limit = 8192
                    if http.mimeType?.lowercased() == "application/json",
                        http.expectedContentLength <= limit
                    {
                        for try await byte in bytes {
                            guard data.count < limit else {
                                data.removeAll()
                                break
                            }
                            data.append(byte)
                        }
                    }
                    throw Self.geminiFailure(http.statusCode, data: data)
                }
                switch http.statusCode {
                case 200: break
                case 402 where api == .gemini: throw ProposalFailure.projectSetup
                case 403 where api == .gemini: throw ProposalFailure.permissionDenied
                case 503 where api == .gemini: throw ProposalFailure.serviceUnavailable
                case 401, 403: throw ProposalFailure.authentication
                case 429: throw ProposalFailure.rateLimited
                case 400, 404, 410, 422: throw ProposalFailure.modelUnavailable
                case 408, 504: throw ProposalFailure.timeout
                case 500...599: throw api == .gemini ? ProposalFailure.serverError : .unavailable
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

    private static func geminiFailure(_ status: Int, data: Data) -> ProposalFailure {
        let response = try? JSONValueParser(data).parse()
        let error = response?["error"]
        let code = error?["code"]?.string
        if status == 429 {
            return code == "quota_exceeded" ? .dailyQuota : .rateLimited
        }
        if code == "authentication"
            || error?["details"]?.array?.contains(where: {
                $0["reason"]?.string == "API_KEY_INVALID"
            }) == true
        {
            return .authentication
        }
        if code == "failed_precondition" || error?["status"]?.string == "FAILED_PRECONDITION" {
            return .projectSetup
        }
        return .invalidRequest
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
}
