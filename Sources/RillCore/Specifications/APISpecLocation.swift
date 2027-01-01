import Foundation

/// An explicit documentation lookup. Constructing a plan never opens a connection.
public struct APISpecLocation: Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        case automatic = "Automatic", document = "Exact spec URL", application = "Application URL"
    }
    public let urls: [String]
    public let origin: String
    public var secure: Bool { origin.hasPrefix("https://") }
    public var searches: Bool { urls.count > 1 }

    public init(_ input: String, mode: Mode = .automatic) throws {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") {
            let authority = String(text.prefix { $0 != "/" }).lowercased()
            let local = ["localhost", "127.0.0.1", "[::1]"].contains {
                authority == $0 || authority.hasPrefix($0 + ":")
            }
            text = (local ? "http://" : "https://") + text
        }
        guard text.utf8.count <= 4000, !text.contains(where: { $0.isWhitespace }),
            !text.contains("\\"), !text.contains("{"), !text.contains("}"),
            var parts = URLComponents(string: text, encodingInvalidCharacters: false),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
            parts.query == nil, parts.percentEncodedHost?.contains("%") == false,
            parts.port.map({ (1...65535).contains($0) }) ?? true,
            parts.url != nil
        else { throw Problem.address }
        parts.scheme = scheme
        parts.fragment = nil
        let path = parts.percentEncodedPath
        parts.percentEncodedPath = ""
        guard let origin = parts.string else { throw Problem.address }
        self.origin = origin
        var base = path
        while base.last == "/" { base.removeLast() }
        let page = [
            "/swagger-ui/index.html", "/swagger-ui.html", "/swagger-ui", "/swagger/index.html",
            "/docs", "/redoc",
        ].first {
            base.lowercased().hasSuffix($0)
        }
        if mode == .document
            || (mode == .automatic && !base.isEmpty && page == nil && !path.hasSuffix("/"))
        {
            urls = [origin + path]
            return
        }
        if let page { base.removeLast(page.count) }
        let paths = [
            "/openapi.json", "/v3/api-docs", "/q/openapi", "/swagger.json",
            "/swagger/v1/swagger.json", "/openapi.yaml", "/v2/api-docs", "/openapi",
        ]
        urls = paths.map { origin + base + $0 }
    }

    public enum Problem: LocalizedError, Equatable {
        case tls(TLSFailure), address, protectedDocument(String), redirect, missing, webPage,
            invalidSpec, unsupported, permission, transport, status(Int), trust, identity, deadline
        public var errorDescription: String? {
            switch self {
            case .tls(let failure): failure.message
            case .address:
                "Enter a host or HTTP(S) address without a username, password or query. For a temporary download link, save the file first."
            case .protectedDocument:
                "Access was denied. Check the exact spec address and sign-in details, or ask for a file."
            case .redirect:
                "The server redirected the download. Paste the final JSON or YAML address. For a sign-in page, download the file in your browser."
            case .missing:
                "No spec found here. Try the application URL with its path prefix, paste the exact spec link or ask for the JSON or YAML file."
            case .webPage:
                "This is a web page. Try Application URL to look for the spec, or paste the direct JSON or YAML link."
            case .invalidSpec:
                "This document could not be opened as Swagger 2.0 or OpenAPI 3.x. Check the version, paths and local references."
            case .unsupported:
                "This spec uses unsupported features. Ask for a bundled Swagger 2.0 or OpenAPI 3.x file with local references."
            case .permission:
                "Use an exact HTTPS spec link for sign-in or a client certificate. For private servers, add your team’s CA file under Certificates."
            case .transport:
                "Cannot reach the application. Check its address, port, VPN and whether the service is running. An internal cluster name may need a reachable route or a local port forward."
            case .status(let code):
                "The server returned HTTP \(code). Check the spec link and whether the application is ready."
            case .trust:
                "Rill couldn’t verify this server. Check its hostname and certificate. For a private issuer, add the team CA under Certificates."
            case .identity:
                "This server needs a client certificate. Use the exact HTTPS spec link and select a TLS profile with the correct identity."
            case .deadline:
                "The spec lookup timed out. Check connectivity or use the exact spec link."
            }
        }
    }

    public func fetch(
        profile: AuthenticationProfile? = nil, tls: TLSProfile? = nil,
        secrets: NamedSecretResolver? = nil, signIn: APIDocumentSignIn? = nil
    ) async throws -> APIDefinition {
        try await resolve(profile: profile, tls: tls, signIn: signIn) { request in
            let response = try await RequestEngine.execute(
                request, environment: nil,
                budget: ResponseBudget(downloadBytes: 8 * 1024 * 1024),
                profiles: profile.map { [$0] } ?? [], secrets: secrets,
                tlsProfiles: tls.map { [$0] } ?? [], followRedirects: false)
            guard response.bodyWasTruncated != true else { throw RillError.responseTooLarge }
            return (response.status, response.body)
        }
    }

    func resolve(
        profile: AuthenticationProfile? = nil, tls: TLSProfile? = nil,
        signIn: APIDocumentSignIn? = nil,
        read: @Sendable (RequestDraft) async throws -> (Int, Data)
    ) async throws -> APIDefinition {
        let identity = tls?.requiresClientIdentity == true || tls?.identityReference != nil
        guard tls?.mode != .insecure, secure || tls == nil,
            profile == nil || signIn == nil,
            (profile == nil && signIn == nil && !identity) || (secure && !searches)
        else { throw Problem.permission }
        let end = ContinuousClock.now.advanced(by: .seconds(searches ? 15 : 30))
        var failure = Problem.missing
        for url in urls {
            try Task.checkCancellation()
            let remaining = end - ContinuousClock.now
            guard remaining >= .seconds(1) else { throw Problem.deadline }
            var request = RequestDraft()
            request.url = url
            request.timeout = Double(remaining.components.seconds)
            try signIn?.apply(to: &request)
            request.authProfileID = profile?.id
            request.tlsProfileID = tls?.id
            let status: Int
            let data: Data
            do {
                (status, data) = try await read(request)
            } catch {
                try Task.checkCancellation()
                if let tls = TLSFailure.classify(error) {
                    switch tls {
                    case .clientCertificateRequired, .clientCertificateRejected,
                        .identityUnavailable:
                        throw Problem.identity
                    case .serverTrust: throw Problem.trust
                    default: throw Problem.tls(tls)
                    }
                }
                if let network = error as? URLError {
                    if network.code == .cancelled { throw CancellationError() }
                    throw network.code == .timedOut ? Problem.deadline : Problem.transport
                }
                throw error
            }
            try Task.checkCancellation()
            switch status {
            case 401, 403: throw Problem.protectedDocument(url)
            case 300...399: failure = .redirect
            case 404, 405, 204: continue
            case 200...299:
                if data.isEmpty { continue }
                if data.first(where: { ![9, 10, 13, 32].contains($0) }) == 60 {
                    if failure == .missing { failure = .webPage }
                    continue
                }
                do {
                    return try APIDefinitionLoader.parse(data, location: url)
                } catch SchemaError.invalid {
                    failure = .invalidSpec
                } catch SchemaError.unsupported {
                    failure = .unsupported
                } catch SchemaError.limit {
                    throw SchemaError.limit
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    failure = .invalidSpec
                }
            default: throw Problem.status(status)
            }
        }
        throw failure
    }
}
