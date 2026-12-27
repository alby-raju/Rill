import Darwin
import Foundation
import RillCore
import RillTransfer

/// libcurl owns no Swift references. All callbacks run synchronously inside perform().
final class TerminalTransfer {
    let options: TerminalOptions
    let request: TerminalRequest
    let deadline: ContinuousClock.Instant?
    let limit: Int
    var display: TerminalDisplay
    var status = 0
    var statusLine = ""
    var headers: [Field] = []
    var offset = 0
    var body = Data()
    var uploaded = Data()
    var sent: [(String, [Field])] = []
    private var wireBytes = 0

    // Only parse outgoing header blocks. Ignore TLS debug records, proxy tunnels
    // and credentials supplied invisibly by netrc or a proxy.
    private func capture(_ bytes: Data) {
        wireBytes += bytes.count
        guard wireBytes <= 1024 * 1024, sent.count < 32 else { return }
        let lines = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\r\n")
        guard let first = lines.first, first.hasPrefix(request.method + " ") else { return }
        var fields: [Field] = []
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon])
            let key = name.lowercased()
            if key.hasPrefix("proxy-") { continue }
            if key == "authorization" && request.header(name) == nil && !options.has("auth") {
                continue
            }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields.append(Field(name: name, value: value))
        }
        sent.append((first, fields))
    }
    var headerBytes = 0
    var received = 0
    var error: Error?
    var stoppedEarly = false
    var streaming = false
    var redirect: URL?
    var intermediate: [(String, [Field])] = []
    var sink: ResponseFileSink?
    var comparing: ResponseFileSink?
    var prefix = 0
    var lastProgress = 0
    var selection: String {
        redirect == nil ? options.selection : options.historySelection
    }
    func header(_ key: String) -> String? {
        headers.first { $0.name.lowercased() == key.lowercased() }?.value
    }

    init(
        _ options: TerminalOptions, request: TerminalRequest, display: TerminalDisplay,
        deadline: ContinuousClock.Instant?, sink: ResponseFileSink?
    ) throws {
        self.options = options
        self.request = request
        self.display = display
        self.sink = sink
        self.deadline = deadline
        limit = try options.integer("max-headers", default: 100, range: 1...10000)
    }

    func acceptHeader(_ bytes: Data) throws {
        try Task.checkCancellation()
        headerBytes += bytes.count
        guard headerBytes <= 1024 * 1024 else { throw RillError.responseTooLarge }
        let line = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .newlines)
        if line.hasPrefix("HTTP/") {
            if status != 0 {
                guard intermediate.count < 32 else { throw RillError.responseTooLarge }
                intermediate.append((statusLine, headers))
                headers = []
                body = Data()
                received = 0
            }
            guard let number = line.split(separator: " ").dropFirst().first.flatMap({ Int($0) }),
                (100...599).contains(number)
            else { throw CLIError.runtime }
            status = number
            statusLine = line
        } else if line.isEmpty && status >= 200 && status != 401 && status != 407 && received == 0
            && !options.has("download") && !options.has("output")
            && !options.selection.contains("b")
            && !(options.historySelection.contains("b") && options.has("follow")
                && [301, 302, 303, 307, 308].contains(status) && header("Location") != nil)
        {
            // A headers-only exchange should not wait for a slow or infinite body.
            try beginBody()
            stoppedEarly = true
        } else if let index = line.firstIndex(of: ":") {
            let name = String(line[..<index])
            guard HTTPEncoding.isHeaderName(name), headers.count < limit else {
                throw CLIError.runtime
            }
            let value = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
            headers.append(Field(name: name, value: value))
        }
    }

    func beginBody() throws {
        if options.has("follow") && [301, 302, 303, 307, 308].contains(status),
            let location = header("Location")
        {
            guard let target = URL(string: location, relativeTo: request.url)?.absoluteURL,
                target.user == nil, target.password == nil,
                ["http", "https"].contains(target.scheme?.lowercased())
            else { throw CLIError.runtime }
            redirect = target
        }
        let history = options.historySelection
        var sentIndex = 0
        for (line, fields) in intermediate {
            if history.contains("H"), sentIndex + 1 < sent.count {
                try display.headers(sent[sentIndex].0, fields: sent[sentIndex].1)
                sentIndex += 1
            }
            if history.contains("h") { try display.headers(line, fields: fields) }
        }
        if selection.contains("H") {
            if let (line, fields) = sent.last {
                try display.headers(line, fields: fields)
            } else {
                try display.headers(request.startLine, fields: request.fields)
            }
        }
        if selection.contains("B") && request.body.exists {
            try display.body(
                request.body.streaming ? uploaded : request.body.data,
                mime: request.header("Content-Type"), response: false)
        }
        if selection.contains("h") { try display.headers(statusLine, fields: headers) }
        let isDownload = options.has("download")
        if redirect == nil && (options.has("output") || isDownload)
            && (!isDownload || (200...299).contains(status))
        {
            if sink == nil && (options.has("output") || options.terminal) {
                let name = options.value("output") ?? downloadName()
                guard !name.isEmpty else { throw CLIError.usage("Use a nonempty output path.") }
                let destination = URL(fileURLWithPath: name).standardizedFileURL
                let inputs = [
                    "cert", "cert-key", "netrc-file", "session", "session-read-only",
                    "session-key-file", "verify", "proxy-ca-cert",
                ]
                for key in inputs {
                    if let path = options.value(key),
                        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
                            == destination.resolvingSymlinksInPath()
                    {
                        throw CLIError.usage("Output conflicts with an input file.")
                    }
                }
                sink = try ResponseFileSink(
                    destination: destination, overwrite: options.has("overwrite"), resumeETag: nil)
            }
            if let sink {
                var combined: [String: String] = [:]
                for field in headers {
                    let key = field.name.lowercased()
                    if combined[key] != nil
                        && ["etag", "content-range", "content-encoding"].contains(key)
                    {
                        throw ResponseDownloadError.invalidResumeResponse
                    }
                    combined[key] = field.value
                }
                guard
                    let response = HTTPURLResponse(
                        url: request.url, statusCode: status, httpVersion: nil,
                        headerFields: combined)
                else { throw CLIError.runtime }
                prefix = try sink.prepareResponse(response, limit: 256 * 1024 * 1024)
            }
        }
        streaming =
            !isDownload && sink == nil && selection.contains("b")
            && (options.has("stream")
                || header("Content-Type")?.lowercased().hasPrefix("text/event-stream") == true)
    }

    private func downloadName() -> String {
        var candidate = request.url.lastPathComponent
        if let disposition = header("Content-Disposition") {
            for part in disposition.components(separatedBy: ";") {
                let fragment = part.trimmingCharacters(in: .whitespaces)
                if fragment.lowercased().hasPrefix("filename=") {
                    candidate = String(fragment.dropFirst(9)).trimmingCharacters(
                        in: CharacterSet(charactersIn: "\""))
                }
            }
        }
        let legal = candidate.unicodeScalars.allSatisfy {
            $0.value >= 32 && $0.value != 127 && $0 != "/" && $0 != "\\" && $0 != ":"
        }
        if candidate.isEmpty || !legal || candidate.hasPrefix(".") || candidate.utf8.count > 220 {
            candidate = "download"
        }
        var name = candidate
        for index in 1...1000 {
            if !FileManager.default.fileExists(atPath: name) { break }
            name = candidate + "-" + String(index)
        }
        return name
    }

    func accept(_ chunk: Data) throws -> Bool {
        try Task.checkCancellation()
        if let comparing {
            guard status == 206, received + chunk.count <= comparing.prefixSize else {
                throw ResponseDownloadError.invalidResumeResponse
            }
            try comparing.comparePrefix(chunk)
            received += chunk.count
            return true
        }
        if received == 0 { try beginBody() }
        if redirect != nil && !selection.contains("b") {
            stoppedEarly = true
            return false
        }
        let saving = options.has("download") && redirect == nil
        if !saving && sink == nil && !selection.contains("b") {
            stoppedEarly = true
            return false
        }
        let maxBytes = saving || streaming ? 256 * 1024 * 1024 : 16 * 1024 * 1024
        guard prefix + received + chunk.count <= maxBytes else { throw RillError.responseTooLarge }
        received += chunk.count
        if redirect == nil, let sink, !saving || (200...299).contains(status) {
            try sink.write(chunk)
        } else if saving {
            if (200...299).contains(status) && !options.terminal && !options.has("output") {
                try display.write(chunk)
            }
        } else if streaming {
            try display.stream(chunk, mime: header("Content-Type"))
        } else {
            body.append(chunk)
        }
        if saving && !options.quiet && (lastProgress == 0 || received - lastProgress >= 256 * 1024)
        {
            try FileHandle.standardError.write(
                contentsOf: Data("\rDownloaded \(prefix+received) bytes".utf8))
            lastProgress = received
        }
        return true
    }

    func finish(elapsed: Double) throws {
        guard status != 0 else { throw CLIError.runtime }
        if let comparing {
            let expected = "bytes 0-\(comparing.prefixSize-1)/"
            guard status == 206, received == comparing.prefixSize,
                let range = header("Content-Range"), range.hasPrefix(expected),
                let total = Int(range.dropFirst(expected.count)), total > received,
                total <= 256 * 1024 * 1024,
                let tag = header("ETag"),
                headers.filter({ $0.name.lowercased() == "etag" }).count == 1,
                headers.filter({ $0.name.lowercased() == "content-range" }).count == 1
            else { throw ResponseDownloadError.invalidResumeResponse }
            try comparing.bindPrefix(etag: tag)
            return
        }
        if received == 0 && !stoppedEarly { try beginBody() }
        if redirect == nil, let sink, !options.has("download") || (200...299).contains(status) {
            try sink.validateCompletion(received: received)
            try sink.commit()
        } else if streaming {
            try display.stream(Data(), mime: header("Content-Type"), finish: true)
        } else if selection.contains("b") && !body.isEmpty {
            try display.body(body, mime: header("Content-Type"), response: true)
        }
        if options.has("download") && redirect == nil && !options.quiet {
            try FileHandle.standardError.write(
                contentsOf: Data("\rHTTP \(status) · \(prefix+received) bytes\n".utf8))
        }
        if selection.contains("m") {
            try display.text(
                String(
                    format: "\nElapsed: %.3f s\nStatus: %d\nSize: %d bytes\n", elapsed, status,
                    received))
        }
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
                uploaded.append(pointer.assumingMemoryBound(to: UInt8.self), count: amount)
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
                        return try transfer.accept(chunk) ? chunk.count : 0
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
                        try transfer.acceptHeader(Data(bytes: bytes, count: size * items))
                        return transfer.stoppedEarly ? 0 : size * items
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
                    Unmanaged<TerminalTransfer>.fromOpaque(context).takeUnretainedValue().capture(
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
            result == CURLE_OK || (stoppedEarly && result == CURLE_WRITE_ERROR)
                || (request.method == "HEAD" && status > 0 && result == CURLE_PARTIAL_FILE
                    && received == 0)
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
        try finish(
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
