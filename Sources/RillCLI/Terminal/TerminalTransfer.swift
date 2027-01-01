import Darwin
import Foundation
import RillCore
import RillTransfer

/// libcurl owns no Swift references. All callbacks run synchronously inside perform().
final class TerminalTransfer {
    let options: TerminalOptions
    let request: TerminalRequest
    let deadline: ContinuousClock.Instant?
    private let response: TerminalResponse
    private var offset = 0
    private var error: Error?
    var status: Int { response.status }
    var redirect: URL? { response.redirect }
    var headers: [Field] { response.headers }

    init(
        _ options: TerminalOptions, request: TerminalRequest, display: TerminalDisplay,
        deadline: ContinuousClock.Instant?, sink: ResponseFileSink?,
        comparing: ResponseFileSink? = nil
    ) throws {
        self.options = options
        self.request = request
        self.deadline = deadline
        response = try TerminalResponse(
            options, request: request, display: display, sink: sink, comparing: comparing)
    }

    private func input(_ pointer: UnsafeMutableRawPointer, count: Int) -> Int {
        guard !Task.isCancelled else { return Int(CURL_READFUNC_ABORT) }
        if !request.body.streaming {
            let length = min(count, request.body.data.count - offset)
            guard length > 0 else { return 0 }
            request.body.data.copyBytes(
                to: pointer.assumingMemoryBound(to: UInt8.self), from: offset..<(offset + length))
            offset += length
            return length
        }
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        while !Task.isCancelled {
            if let deadline, .now >= deadline { break }
            let ready = Darwin.poll(&descriptor, 1, 50)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            if ready < 0 { break }
            let amount = Darwin.read(STDIN_FILENO, pointer, count)
            if amount < 0 && errno == EINTR { continue }
            guard amount >= 0, offset + amount <= 256 * 1024 * 1024 else { break }
            if !options.quiet
                && (options.selection.contains("B")
                    || options.historySelection.contains("B"))
            {
                response.uploaded.append(pointer.assumingMemoryBound(to: UInt8.self), count: amount)
            }
            offset += amount
            return amount
        }
        return Int(CURL_READFUNC_ABORT)
    }

    func perform() throws {
        try Task.checkCancellation()
        let start = ContinuousClock.now
        let milliseconds: Int
        if let deadline {
            let duration = start.duration(to: deadline).components
            milliseconds =
                Int(duration.seconds) * 1000 + Int(duration.attoseconds / 1_000_000_000_000_000)
            guard milliseconds > 0 else { throw TerminalFailure.timeout }
        } else {
            // Explicit --timeout=0 disables the transfer deadline, not cancellation
            // or any of the byte, header and redirect bounds.
            milliseconds = 0
        }
        if let path = options.value("cert")?.lowercased(),
            !path.hasSuffix(".p12"), !path.hasSuffix(".pfx")
        {
            rill_select_pem_backend()
        }
        guard let easy = curl_easy_init() else { throw CLIError.runtime }
        var list: UnsafeMutablePointer<curl_slist>?
        defer {
            curl_easy_cleanup(easy)
            curl_slist_free_all(list)
        }
        func check(_ code: CURLcode) throws {
            guard code == CURLE_OK else {
                throw CLIError.usage("Transport option unavailable on this Mac.")
            }
        }
        func text(_ key: CURLoption, _ value: String) throws {
            guard !value.contains("\0") else { throw CLIError.usage("Invalid option value.") }
            try check(rill_text(easy, key, value))
        }
        func number(_ key: CURLoption, _ value: Int) throws {
            try check(rill_number(easy, key, value))
        }
        func append(_ line: String) throws {
            guard let result = curl_slist_append(list, line) else { throw CLIError.runtime }
            list = result
        }
        try text(CURLOPT_URL, request.url.absoluteString)
        try text(CURLOPT_PROTOCOLS_STR, "http,https")
        try number(CURLOPT_NOSIGNAL, 1)
        try number(CURLOPT_TIMEOUT_MS, milliseconds)
        try number(CURLOPT_FOLLOWLOCATION, 0)
        try number(CURLOPT_SUPPRESS_CONNECT_HEADERS, 1)
        try number(CURLOPT_HTTP_VERSION, rill_http11())
        if options.has("path-as-is") { try number(CURLOPT_PATH_AS_IS, 1) }
        if request.header("Accept-Encoding") == nil && !request.unset.contains("accept-encoding") {
            try text(CURLOPT_ACCEPT_ENCODING, "")
        }
        try configureSecurity(text: text, number: number) { bytes in
            try check(rill_key_pem(easy, bytes.baseAddress, bytes.count))
        }
        if request.body.exists {
            try number(CURLOPT_UPLOAD, 1)
            if !options.has("chunked") { try number(CURLOPT_INFILESIZE, request.body.data.count) }
        }
        if request.method == "HEAD" && !request.body.exists { try number(CURLOPT_NOBODY, 1) }
        try text(CURLOPT_CUSTOMREQUEST, request.method)
        for field in request.fields {
            // Let libcurl frame the initial empty Digest challenge separately from a replayed upload.
            if request.credentials != nil && field.name.lowercased() == "content-length" {
                continue
            }
            try append(field.name + (field.value.isEmpty ? ";" : ": " + field.value))
        }
        for key in request.unset { try append(key + ":") }
        if request.header("Expect") == nil { try append("Expect:") }
        let context = Unmanaged.passUnretained(self).toOpaque()
        try check(
            rill_callbacks(
                easy, context,
                { bytes, size, items, context in
                    guard let bytes, let context else { return 0 }
                    let transfer = Unmanaged<TerminalTransfer>.fromOpaque(context)
                        .takeUnretainedValue()
                    do {
                        let chunk = Data(bytes: bytes, count: size * items)
                        return try transfer.response.accept(chunk) ? chunk.count : 0
                    } catch {
                        transfer.error = error
                        return 0
                    }
                },
                { bytes, size, items, context in
                    guard let bytes, let context else { return 0 }
                    let transfer = Unmanaged<TerminalTransfer>.fromOpaque(context)
                        .takeUnretainedValue()
                    do {
                        try transfer.response.acceptHeader(Data(bytes: bytes, count: size * items))
                        return transfer.response.stoppedEarly ? 0 : size * items
                    } catch {
                        transfer.error = error
                        return 0
                    }
                },
                { bytes, size, items, context in
                    guard let bytes, let context else { return 0 }
                    return Unmanaged<TerminalTransfer>.fromOpaque(context).takeUnretainedValue()
                        .input(bytes, count: size * items)
                },
                { context, offset, origin in
                    guard let context, origin == SEEK_SET else {
                        return Int32(CURL_SEEKFUNC_CANTSEEK)
                    }
                    let transfer = Unmanaged<TerminalTransfer>.fromOpaque(context)
                        .takeUnretainedValue()
                    guard !transfer.request.body.streaming,
                        (0...transfer.request.body.data.count).contains(Int(offset))
                    else {
                        return Int32(CURL_SEEKFUNC_CANTSEEK)
                    }
                    transfer.offset = Int(offset)
                    return Int32(CURL_SEEKFUNC_OK)
                }, { _, _, _, _, _ in Task.isCancelled ? 1 : 0 }, list))
        if options.selection.contains("H") || options.historySelection.contains("H") {
            try check(
                rill_wire_headers(easy, context) { _, kind, bytes, count, context in
                    guard kind == CURLINFO_HEADER_OUT, let bytes, let context, count <= 1024 * 1024
                    else { return 0 }
                    Unmanaged<TerminalTransfer>.fromOpaque(context).takeUnretainedValue().response
                        .capture(
                            Data(bytes: bytes, count: count))
                    return 0
                })
        }
        var tlsError: UInt32 = 0
        let result = rill_perform(easy, &tlsError)
        try Task.checkCancellation()
        if let error { throw error }
        if result == CURLE_OPERATION_TIMEDOUT
            || (result == CURLE_ABORTED_BY_CALLBACK && deadline.map { .now >= $0 } == true)
        {
            throw TerminalFailure.timeout
        }
        guard
            result == CURLE_OK || (response.stoppedEarly && result == CURLE_WRITE_ERROR)
                || (request.method == "HEAD" && status > 0 && result == CURLE_PARTIAL_FILE
                    && response.received == 0)
        else {
            if options.count("quiet") < 2 && (options.has("debug") || options.has("traceback")) {
                var detail = String(cString: curl_easy_strerror(result))
                if result == CURLE_SSL_CONNECT_ERROR {
                    if tlsError != 0 { detail += String(format: " (TLS error %08X)", tlsError) }
                    detail += " · " + String(cString: curl_version())
                }
                try FileHandle.standardError.write(
                    contentsOf: Data("libcurl \(result.rawValue): \(detail)\n".utf8))
            }
            switch result {
            case CURLE_PEER_FAILED_VERIFICATION, CURLE_SSL_ISSUER_ERROR,
                CURLE_SSL_INVALIDCERTSTATUS:
                throw TLSFailure.serverTrust
            case CURLE_SSL_CACERT_BADFILE: throw TLSFailure.configuration
            case CURLE_SSL_CERTPROBLEM: throw TLSFailure.identityUnavailable
            case CURLE_SSL_CLIENTCERT: throw TLSFailure.clientCertificateRequired
            case CURLE_SSL_CONNECT_ERROR, CURLE_SSL_CIPHER: throw TLSFailure.handshake
            default: throw CLIError.runtime
            }
        }
        try response.finish(
            elapsed: options.timeout - Double(milliseconds) / 1000
                + start.duration(to: .now).secondsValue)
    }

    private static func tlsVersion(_ options: TerminalOptions) throws -> Int {
        switch options.value("ssl")?.lowercased() {
        case nil, "auto", "ssl2.3": return Int(CURL_SSLVERSION_TLSv1_2)
        case "tls1.2", "1.2": return Int(CURL_SSLVERSION_TLSv1_2 | CURL_SSLVERSION_MAX_TLSv1_2)
        case "tls1.3", "1.3": return Int(CURL_SSLVERSION_TLSv1_3 | CURL_SSLVERSION_MAX_TLSv1_3)
        default: throw TerminalFailure.invalidOption("Select tls1.2, tls1.3 or auto.")
        }
    }

    /// Validate the transport syntax before stdin, password prompts or session writes.
    /// Offline requests do not read private keys or contact a proxy.
    static func validate(_ options: TerminalOptions) throws {
        _ = try tlsVersion(options)
        _ = try explicitProxies(options)
        _ = try options.integer("max-headers", default: 100, range: 1...10000)
        _ = try options.integer("max-redirects", default: 30, range: 0...100)
        for name in ["verify", "ciphers", "cert", "cert-key", "proxy-ca-cert", "netrc-file"] {
            if let value = options.value(name),
                value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                throw TerminalFailure.invalidOption("Supply a nonempty --\(name) value.")
            }
        }
    }

    private func configureSecurity(
        text: (CURLoption, String) throws -> Void, number: (CURLoption, Int) throws -> Void,
        keyBytes: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        let verification = options.value("verify") ?? "yes"
        switch verification.lowercased() {
        case "yes", "true": break
        case "no", "false":
            try number(CURLOPT_SSL_VERIFYPEER, 0)
            try number(CURLOPT_SSL_VERIFYHOST, 0)
        default: try text(CURLOPT_CAINFO, verification)
        }
        try number(CURLOPT_SSLVERSION, Self.tlsVersion(options))
        if let ciphers = options.value("ciphers") {
            try text(CURLOPT_SSL_CIPHER_LIST, ciphers)
        }
        if let cert = options.value("cert") {
            guard request.url.scheme == "https" else {
                throw CLIError.usage("Client certificates require HTTPS.")
            }
            try text(CURLOPT_SSLCERT, cert)
            let p12 = cert.lowercased().hasSuffix(".p12") || cert.lowercased().hasSuffix(".pfx")
            try text(CURLOPT_SSLCERTTYPE, p12 ? "P12" : "PEM")
            let key = options.value("cert-key")
            let source =
                p12
                ? nil
                : try? BoundedFileInput.read(
                    URL(fileURLWithPath: key ?? cert), limit: 1024 * 1024)
            var pass = options.value("cert-key-pass")
            if pass == "-" || (pass == nil && source?.range(of: Data("ENCRYPTED".utf8)) != nil) {
                pass = try TerminalRequest.prompt("Client key password: ")
            }
            var inMemory = false
            if let pass, let source {
                inMemory = try EncryptedPKCS8.withPEMKey(
                    in: source, passphrase: pass, use: keyBytes)
            }
            if !inMemory {
                if let key { try text(CURLOPT_SSLKEY, key) }
                if let pass { try text(CURLOPT_KEYPASSWD, pass) }
            }
        }
        if let credentials = request.credentials {
            try number(CURLOPT_HTTPAUTH, Int(rill_digest()))
            try text(CURLOPT_USERPWD, credentials)
        } else if request.header("Authorization") == nil && !request.unset.contains("authorization")
            && !options.has("ignore-netrc")
        {
            if let path = options.value("netrc-file") {
                try text(CURLOPT_NETRC_FILE, path)
                try number(CURLOPT_NETRC, rill_netrc_optional())
            } else if request.url.scheme == "https"
                && !["no", "false"].contains(verification.lowercased())
            {
                try number(CURLOPT_NETRC, rill_netrc_optional())
            }
        }
        if let path = options.value("proxy-ca-cert") {
            try text(CURLOPT_PROXY_CAINFO, path)
        }
        let proxies = try Self.explicitProxies(options)
        let scheme = request.url.scheme?.lowercased() ?? ""
        let bypass = options.settings["proxy-bypass"]?.joined(separator: ",")
        if let proxy = proxies[scheme] ?? proxies["all"] {
            // NO_PROXY applies to environment-selected proxies. An explicit
            // --proxy must not silently connect directly because of NO_PROXY.
            try text(CURLOPT_PROXY, proxy)
            try text(CURLOPT_NOPROXY, bypass ?? "")
        } else {
            let env = ProcessInfo.processInfo.environment
            func environmentProxy(_ key: String) -> String? {
                // CGI maps incoming Proxy headers to HTTP_PROXY. Never trust
                // that uppercase variable in a request-handler environment.
                let cgi = key == "http_proxy" && env["REQUEST_METHOD"] != nil
                guard let value = env[key] ?? (cgi ? nil : env[key.uppercased()]),
                    !value.isEmpty
                else { return nil }
                return value
            }
            let proxy = environmentProxy(scheme + "_proxy") ?? environmentProxy("all_proxy")
            try text(CURLOPT_PROXY, proxy ?? "")
            try text(CURLOPT_NOPROXY, bypass ?? env["no_proxy"] ?? env["NO_PROXY"] ?? "")
        }
    }

    private static func explicitProxies(_ options: TerminalOptions) throws -> [String: String] {
        var proxies: [String: String] = [:]
        for entry in options.settings["proxy"] ?? [] {
            let split = entry.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let scoped =
                split.count == 2 && ["http", "https", "all"].contains(split[0])
                && !split[1].hasPrefix("//")
            let address = scoped ? String(split[1]) : entry
            guard let proxy = URLComponents(string: address),
                let scheme = proxy.scheme?.lowercased(),
                ["http", "https", "socks4", "socks4a", "socks5", "socks5h"].contains(scheme),
                proxy.host?.isEmpty == false, ["", "/"].contains(proxy.percentEncodedPath),
                proxy.query == nil, proxy.fragment == nil, (1...65535).contains(proxy.port ?? 80)
            else {
                throw CLIError.usage("Invalid proxy URL.")
            }
            proxies[scoped ? String(split[0]) : "all"] = address
        }
        return proxies
    }
}

private extension Duration {
    var secondsValue: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
