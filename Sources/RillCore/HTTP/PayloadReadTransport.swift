import Foundation
import Network
import Security
import Synchronization

/// One HTTP/1.1 write per hop for reviewed GET/HEAD and reads with payloads.
/// Every hop has its own connection. RequestEngine still owns preparation,
/// origin credentials, response validation, redaction and download commit.
enum PayloadReadTransport {
    struct Result {
        var http: HTTPURLResponse
        var headers: [Field]
        var headersAt = ProcessInfo.processInfo.systemUptime
        var count = 0
        var body = Data()
    }

    private static func connection(_ url: URL, _ delegate: HTTPTransportDelegate) throws
        -> NWConnection
    {
        if let target = delegate.retryTarget, !target.permits(url) {
            throw FileTLSError.invalidOrigin
        }
        let secure = url.scheme?.lowercased() == "https"
        guard let name = url.host(), !name.isEmpty,
            let portNumber = UInt16(exactly: url.port ?? (secure ? 443 : 80)), portNumber > 0,
            let port = NWEndpoint.Port(rawValue: portNumber)
        else { throw RillError.invalidURL }
        let host = name.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let parameters: NWParameters
        if secure {
            let options = NWProtocolTLS.Options()
            let tls = options.securityProtocolOptions
            sec_protocol_options_set_min_tls_protocol_version(tls, .TLSv12)
            if ReviewedTraffic.current != nil {
                sec_protocol_options_set_tls_resumption_enabled(tls, false)
            }
            sec_protocol_options_set_tls_server_name(tls, host)
            sec_protocol_options_add_tls_application_protocol(tls, "http/1.1")
            if let profile = delegate.profile, profile.mode != .system {
                sec_protocol_options_set_verify_block(
                    tls,
                    { _, trust, finish in
                        let reference = sec_trust_copy_ref(trust).takeRetainedValue()
                        if profile.mode != .insecure,
                            let reason = TLSProfiles.trustFailure(
                                reference, host: host, profile: profile)
                        {
                            delegate.rejectTLS(.serverCertificateUntrusted, reason: reason)
                            finish(false)
                        } else {
                            finish(true)
                        }
                    }, DispatchQueue(label: "app.rill.payload-trust"))
            }
            if let identity = delegate.identity {
                let local: sec_identity_t?
                if let chain = delegate.certificates, !chain.isEmpty {
                    local = sec_identity_create_with_certificates(identity, chain as CFArray)
                } else {
                    local = sec_identity_create(identity)
                }
                guard let local else { throw URLError(.clientCertificateRequired) }
                sec_protocol_options_set_local_identity(tls, local)
            }
            parameters = NWParameters(tls: options)
        } else {
            parameters = .tcp
        }
        if let proxy = delegate.transport.proxy {
            let context = NWParameters.PrivacyContext(description: "Rill scoped HTTP proxy")
            context.proxyConfigurations = [proxy]
            parameters.setPrivacyContext(context)
        }
        return NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
    }

    private static func isCertificateFailure(_ error: Error) -> Bool {
        guard case NWError.tls(let status) = error else { return false }
        return TLSFailure.certificateFailure(status) != nil
    }

    static func run(
        _ input: URLRequest, delegate: HTTPTransportDelegate, jar: CookieJar?,
        budget: ResponseBudget, headersOnly: Bool, download: ResponseFileSink?
    ) async throws -> Result {
        let deadline = ContinuousClock.now.advanced(by: .seconds(input.timeoutInterval))
        var request = input
        var hop = 0
        var payload = true
        while let url = request.url {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            let channel = try connection(url, delegate)
            let remaining = ContinuousClock.now.duration(to: deadline).components
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
            timer.schedule(deadline: .now() + max(0, seconds))
            timer.setEventHandler { channel.forceCancel() }
            timer.resume()
            defer {
                timer.cancel()
                channel.cancel()
            }
            // Network.framework may leave an untrusted chain in .waiting until
            // the request times out. Preserve the cause before cancelling I/O.
            let rejected = Mutex<TLSFailure?>(nil)
            if url.scheme?.lowercased() == "https" {
                channel.stateUpdateHandler = { [weak channel] state in
                    guard case .waiting(let error) = state,
                        delegate.tlsRejection != nil || isCertificateFailure(error)
                    else { return }
                    rejected.withLock { $0 = TLSFailure.classify(error) }
                    channel?.forceCancel()
                }
            }
            channel.start(queue: DispatchQueue.global(qos: .userInitiated))
            let active = request
            let file = payload ? delegate.prepared.temporaryBody : nil
            let result: Result
            do {
                result = try await withTaskCancellationHandler {
                    let reader = Reader(channel)
                    try await reader.write(active, file: file)
                    var response = try await reader.headers(url)
                    let status = response.http.statusCode
                    if let jar {
                        for field in response.headers where field.name.lowercased() == "set-cookie"
                        {
                            for cookie in HTTPCookie.cookies(
                                withResponseHeaderFields: ["Set-Cookie": field.value], for: url)
                            {
                                if CookieSessionOrigin(url)?.permits(cookie.domain) == true {
                                    jar.store(cookie)
                                }
                            }
                        }
                    }
                    jar?.observeLocalCookies(response.http)
                    if [301, 302, 303, 307, 308].contains(status),
                        let location = response.http.value(forHTTPHeaderField: "Location"),
                        let target = URL(string: location, relativeTo: url)?.absoluteURL
                    {
                        hop += 1
                        let decision: HTTPRedirectHop.Decision
                        if !delegate.followRedirects {
                            decision = .disabled
                        } else if CookieSessionOrigin(target) == nil
                            || CookieSessionOrigin(target) != CookieSessionOrigin(url)
                        {
                            decision = .crossOrigin
                        } else if hop > (delegate.transport.maximumRedirects ?? 20) {
                            decision = .limit
                        } else {
                            decision = .followed
                        }
                        delegate.transport.traceRedirect?(
                            .init(status: status, number: hop, decision: decision))
                        if decision == .followed {
                            request.url = target
                            if status == 303 {
                                payload = false
                                request.httpBody = nil
                                request.httpBodyStream = nil
                                for name in request.allHTTPHeaderFields?.keys.map({ $0 }) ?? []
                                where name.lowercased().hasPrefix("content-") {
                                    request.setValue(nil, forHTTPHeaderField: name)
                                }
                            }
                            jar?.applyCookies(to: &request)
                            return response
                        }
                    }
                    request.url = nil
                    if headersOnly || active.httpMethod == "HEAD" { return response }
                    if download != nil && !(200...299).contains(status) { return response }
                    let maximum =
                        delegate.transport.stream != nil && download == nil
                        ? Int.max : budget.downloadBytes
                    let prefix = try download?.prepareResponse(response.http, limit: maximum) ?? 0
                    if [204, 205, 304].contains(status) {
                        try download?.validateCompletion(received: 0)
                        return response
                    }
                    if let coding = response.http.value(forHTTPHeaderField: "Content-Encoding"),
                        coding.lowercased() != "identity"
                    {
                        throw URLError(.cannotDecodeContentData)
                    }
                    try await reader.body(response.headers, maximum: maximum - prefix) { piece in
                        if let download {
                            try download.write(piece)
                        } else if let writer = delegate.transport.stream {
                            try writer(
                                piece, { Task.isCancelled || ContinuousClock.now >= deadline })
                        } else {
                            response.body.append(piece)
                        }
                        response.count += piece.count
                    }
                    try download?.validateCompletion(received: response.count)
                    response.count += prefix
                    return response
                } onCancel: {
                    channel.forceCancel()
                }
            } catch {
                try Task.checkCancellation()
                if let rejection = delegate.tlsRejection { throw rejection }
                if ContinuousClock.now >= deadline { throw URLError(.timedOut) }
                if let reason = rejected.withLock({ $0 })
                    ?? (isCertificateFailure(error) ? TLSFailure.classify(error) : nil)
                {
                    // A client identity failure must never suggest a server trust override.
                    if reason == .clientCertificateRejected {
                        throw URLError(.clientCertificateRejected)
                    }
                    if reason == .clientCertificateRequired {
                        throw URLError(.clientCertificateRequired)
                    }
                    var info: [String: Any] = [NSUnderlyingErrorKey: reason]
                    if delegate.profile == nil,
                        let origin = URL(string: "/", relativeTo: url)?.absoluteURL
                    {
                        info[NSURLErrorFailingURLErrorKey] = origin
                    }
                    throw URLError(.serverCertificateUntrusted, userInfo: info)
                }
                throw error
            }
            try Task.checkCancellation()
            if request.url == nil { return result }
        }
        throw RillError.invalidURL
    }

    // A later read with unsupported framing must fail before an earlier write.
    static func validateReviewed(_ request: URLRequest) throws {
        guard request.httpMethod == "GET" || request.httpMethod == "HEAD" else { return }
        do {
            _ = try requestHead(request, file: nil)
        } catch {
            throw ReviewedSessionError.readTransport
        }
    }

    private static func requestHead(_ request: URLRequest, file: URL?) throws -> (Data, Int?) {
        guard let url = request.url, let host = url.host(), let method = request.httpMethod,
            ["GET", "HEAD"].contains(method), !host.contains("%"),
            request.value(forHTTPHeaderField: "Transfer-Encoding") == nil,
            request.value(forHTTPHeaderField: "Proxy-Authorization") == nil
        else { throw RillError.invalidURL }
        let path = url.path(percentEncoded: true)
        let target =
            (path.isEmpty ? "/" : path)
            + (url.query(percentEncoded: true).map { "?" + $0 } ?? "")
        let authority = host + (url.port.map { ":\($0)" } ?? "")
        if let explicit = request.value(forHTTPHeaderField: "Host"),
            explicit.lowercased() != authority.lowercased()
        {
            throw RillError.invalidHeader("Host")
        }
        for (name, expected) in [("Connection", "close"), ("Accept-Encoding", "identity")] {
            if let explicit = request.value(forHTTPHeaderField: name),
                explicit.lowercased() != expected
            {
                throw RillError.invalidHeader(name)
            }
        }
        let declared = request.value(forHTTPHeaderField: "Content-Length")
        let length: Int?
        if file != nil {
            guard let declared, let count = Int(declared), count >= 0 else {
                throw UploadError.unavailable
            }
            length = count
        } else if let body = request.httpBody {
            length = body.count
        } else {
            length = declared == "0" ? 0 : nil
        }
        if let declared, length.map(String.init) != declared {
            throw RillError.invalidHeader("Content-Length")
        }
        var message =
            "\(method) \(target) HTTP/1.1\r\nHost: \(authority)\r\nConnection: close\r\n"
        if let length { message += "Content-Length: \(length)\r\n" }
        if request.value(forHTTPHeaderField: "Accept-Encoding") == nil {
            message += "Accept-Encoding: identity\r\n"
        }
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            if ["content-length", "host", "connection"].contains(name.lowercased()) {
                continue
            }
            guard HTTPEncoding.isHeaderName(name), !value.contains("\r"), !value.contains("\n")
            else { throw RillError.invalidHeader(name) }
            message += "\(name): \(value)\r\n"
        }
        guard message.utf8.count <= 1024 * 1024 else { throw UploadError.tooLarge }
        return (Data((message + "\r\n").utf8), length)
    }

    private final class Reader {
        let connection: NWConnection
        private var pending = Data()
        private var ended = false
        private let invalid = URLError(.badServerResponse)
        init(_ connection: NWConnection) { self.connection = connection }

        private func send(_ bytes: Data) async throws {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                connection.send(
                    content: bytes,
                    completion: .contentProcessed { error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume()
                        }
                    })
            }
        }
        func write(_ request: URLRequest, file: URL?) async throws {
            let (head, length) = try requestHead(request, file: file)
            try await send(head)
            if let file, let length {
                let input = try FileHandle(forReadingFrom: file)
                defer { try? input.close() }
                var remaining = length
                while remaining > 0 {
                    guard let piece = try input.read(upToCount: min(remaining, 65536)),
                        !piece.isEmpty
                    else { throw UploadError.changed }
                    try await send(piece)
                    remaining -= piece.count
                }
            } else if let bytes = request.httpBody, !bytes.isEmpty {
                try await send(bytes)
            }
        }
        private func read() async throws {
            try Task.checkCancellation()
            guard !ended else { throw URLError(.networkConnectionLost) }
            let (data, done): (Data?, Bool) = try await withCheckedThrowingContinuation { reply in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
                    data, _, done, error in
                    if let error {
                        reply.resume(throwing: error)
                    } else {
                        reply.resume(returning: (data, done))
                    }
                }
            }
            if let data { pending.append(data) }
            ended = done
        }

        private func line(_ remaining: inout Int) async throws -> String {
            let newline = Data([13, 10])
            while true {
                if let boundary = pending.range(of: newline) {
                    let raw = pending[..<boundary.lowerBound]
                    guard raw.count <= 65536 else { throw invalid }
                    remaining -= raw.count + 2
                    guard remaining >= 0,
                        !raw.contains(where: { ($0 < 32 && $0 != 9) || $0 == 127 })
                    else { throw invalid }
                    pending.removeSubrange(..<boundary.upperBound)
                    return String(decoding: raw, as: UTF8.self)
                }
                guard pending.count <= min(65536, remaining) else { throw invalid }
                try await read()
            }
        }

        func headers(_ url: URL) async throws -> Result {
            var remaining = 1024 * 1024
            for _ in 0..<16 {
                let first = try await line(&remaining).split(separator: " ", maxSplits: 2)
                guard first.count >= 2, ["HTTP/1.1", "HTTP/1.0"].contains(first[0]),
                    let status = Int(first[1]), (100...599).contains(status), status != 101
                else { throw invalid }
                var fields: [Field] = []
                var dictionary: [String: String] = [:]
                while true {
                    let header = try await line(&remaining)
                    if header.isEmpty { break }
                    guard fields.count < 1024, let colon = header.firstIndex(of: ":") else {
                        throw invalid
                    }
                    let name = String(header[..<colon])
                    guard HTTPEncoding.isHeaderName(name) else { throw invalid }
                    let value = header[header.index(after: colon)...].trimmingCharacters(
                        in: .whitespaces)
                    let key = name.lowercased()
                    if dictionary[key] != nil,
                        [
                            "content-length", "transfer-encoding", "location", "etag",
                            "content-range",
                        ].contains(key)
                    {
                        throw invalid
                    }
                    fields.append(Field(name: name, value: value))
                    dictionary[key] = value
                }
                if status < 200 { continue }
                guard dictionary["transfer-encoding"] == nil || dictionary["content-length"] == nil,
                    let http = HTTPURLResponse(
                        url: url, statusCode: status, httpVersion: String(first[0]),
                        headerFields: dictionary)
                else { throw invalid }
                return Result(http: http, headers: fields)
            }
            throw invalid
        }

        func body(_ headers: [Field], maximum: Int, write: (Data) throws -> Void) async throws {
            var budget = maximum
            func emit(_ length: Int) async throws {
                guard length <= budget else { throw RillError.responseTooLarge }
                budget -= length
                var count = length
                while count > 0 {
                    try Task.checkCancellation()
                    if pending.isEmpty {
                        try await read()
                        continue
                    }
                    let amount = min(count, pending.count)
                    try write(Data(pending.prefix(amount)))
                    pending.removeFirst(amount)
                    count -= amount
                }
            }
            if let encoding = headers.first(where: { $0.name.lowercased() == "transfer-encoding" })
            {
                guard encoding.value.lowercased() == "chunked" else { throw invalid }
                var framing = 4 * 1024 * 1024
                while true {
                    let raw = try await line(&framing).prefix(while: { $0 != ";" })
                    guard !raw.isEmpty, raw.allSatisfy(\.isHexDigit),
                        let length = Int(raw, radix: 16)
                    else { throw invalid }
                    if length == 0 {
                        while !(try await line(&framing)).isEmpty {}
                        break
                    }
                    try await emit(length)
                    guard try await line(&framing).isEmpty else { throw invalid }
                }
            } else if let field = headers.first(where: { $0.name.lowercased() == "content-length" })
            {
                guard field.value.utf8.allSatisfy({ (48...57).contains($0) }),
                    let size = Int(field.value)
                else { throw invalid }
                try await emit(size)
            } else {
                while !pending.isEmpty || !ended {
                    if pending.isEmpty { try await read() }
                    try await emit(pending.count)
                }
            }
        }
    }
}
