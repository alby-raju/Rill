import XCTest

@testable import RillCore

@MainActor final class TransportTests: XCTestCase {
    private func draft(_ path: String) throws -> RequestDraft {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip(
                "Start scripts/http-fixture.py and set RILL_TEST_BASE_URL to run loopback transport checks."
            )
        }
        var request = RequestDraft()
        request.url = base + path
        return request
    }
    func testCookieJarReusesScopedCookiesAndKeepsOtherSessionsIsolated() async throws {
        let jar = CookieJar()
        _ = try await RequestEngine.execute(
            try draft("/cookie/set"), environment: nil, cookieJar: jar)
        XCTAssertTrue(jar.cookies.contains { $0.name == "session" && $0.isHTTPOnly })
        XCTAssertTrue(jar.cookies.contains { $0.name == "scoped" })
        XCTAssertFalse(jar.cookies.contains { $0.name == "foreign" })

        let echo = try draft("/echo")
        let regular = try await cookieHeader(echo, jar: jar)
        XCTAssertEqual(regular, "session=fixture")
        let scoped = try await cookieHeader(draft("/echo/scoped/nested"), jar: jar)
        XCTAssertEqual(
            Set(scoped.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }),
            ["scoped=fixture", "session=fixture"])
        let otherPath = try await cookieHeader(draft("/echo/scoped-other"), jar: jar)
        XCTAssertEqual(otherPath, regular)

        var otherHost = echo
        var url = try XCTUnwrap(URLComponents(string: echo.url))
        url.host = "localhost"
        otherHost.url = try XCTUnwrap(url.string)
        let other = try await cookieHeader(otherHost, jar: jar)
        XCTAssertEqual(other, "")
        let newJar = try await cookieHeader(echo, jar: CookieJar())
        XCTAssertEqual(newJar, "")
        let disabled = try await cookieHeader(echo)
        XCTAssertEqual(disabled, "")

        _ = try await RequestEngine.execute(
            try draft("/cookie/expire"), environment: nil, cookieJar: jar)
        let expired = try await cookieHeader(echo, jar: jar)
        XCTAssertEqual(expired, "")
        jar.removeAll()
        XCTAssertTrue(jar.cookies.isEmpty)
    }

    func testWorkbenchLoginReplaysAndRotatesSessionAcrossNewRequests() async throws {
        let jar = CookieJar()
        var login = try draft("/echo/login")
        login.method = .POST
        _ = try await WorkflowEngine.execute(login, variables: [:], cookieJar: jar)
        let session = try XCTUnwrap(jar.cookies.first { $0.name == "JSESSIONID" })
        XCTAssertTrue(session.isHTTPOnly)
        let next = try draft("/echo/account")
        XCTAssertNotEqual(next.id, login.id)
        let url = try XCTUnwrap(URL(string: next.url))
        XCTAssertEqual(jar.match(session, for: url), .eligible)
        XCTAssertEqual(
            jar.match(session, for: URL(string: "https://example.invalid/echo")!), .differentHost)
        XCTAssertEqual(
            jar.match(session, for: URL(string: try draft("/echo-other").url)!), .differentPath)
        let exchange = try await WorkflowEngine.execute(next, variables: [:], cookieJar: jar)
            .exchange
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: exchange.body) as? [String: Any])
        let headers = try XCTUnwrap(object["headers"] as? [String: String])
        XCTAssertEqual(
            headers.first { $0.key.lowercased() == "cookie" }?.value, "JSESSIONID=initial")
        let recorded = exchange.preparedRequest?.headers.first { $0.name.lowercased() == "cookie" }
        XCTAssertEqual(recorded?.value, "[redacted]")
        var manual = next
        manual.headers = [Field(name: "cookie", value: "user=manual")]
        let explicit = try await cookieHeader(manual, jar: jar)
        XCTAssertEqual(explicit, "user=manual")
        let rotated = try await cookieHeader(draft("/echo/rotate"), jar: jar)
        XCTAssertEqual(rotated, "JSESSIONID=rotated")
        let outside = try await cookieHeader(draft("/echo/leave"), jar: jar)
        XCTAssertEqual(outside, "")
        let again = try await cookieHeader(next, jar: jar)
        XCTAssertEqual(again, "JSESSIONID=rotated")
    }

    func testCookieJarCapturesRedirectCookiesAndSupportsRemoval() async throws {
        let jar = CookieJar()
        let redirect = try await cookieHeader(draft("/cookie/redirect"), jar: jar)
        XCTAssertEqual(redirect, "redirect=fixture")
        let cookie = try XCTUnwrap(jar.cookies.first)
        jar.remove(cookie)
        let afterRemoval = try await cookieHeader(draft("/echo"), jar: jar)
        XCTAssertEqual(afterRemoval, "")
    }

    private func cookieHeader(_ request: RequestDraft, jar: CookieJar? = nil) async throws -> String
    {
        let exchange = try await RequestEngine.execute(request, environment: nil, cookieJar: jar)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: exchange.body) as? [String: Any])
        let headers = try XCTUnwrap(object["headers"] as? [String: String])
        return headers.first { $0.key.lowercased() == "cookie" }?.value ?? ""
    }

    func testRealResponseAndChecks() async throws {
        var request = try draft("/json")
        request.expectedStatus = "200"
        request.bodyContains = "hello from fixture"
        let exchange = try await RequestEngine.execute(request, environment: nil)
        XCTAssertEqual(exchange.status, 200)
        XCTAssertTrue(exchange.checks.allSatisfy(\.passed))
        XCTAssertTrue(
            exchange.headers.contains { $0.name.lowercased() == "x-fixture" && $0.value == "Rill" })
    }
    func testOversizedResponseIsRejected() async throws {
        let request = try draft("/large")
        do {
            _ = try await RequestEngine.execute(request, environment: nil)
            XCTFail("Oversized response was accepted")
        } catch RillError.responseTooLarge {}
    }
    func testCancellationInterruptsTransport() async throws {
        try await checkCancellation(whileWaitingFor: "headers")
    }

    private func checkCancellation(whileWaitingFor phase: String) async throws {
        let path = "/hold/" + UUID().uuidString
        let request = try draft(path + "/" + phase)
        let task = Task { try await RequestEngine.execute(request, environment: nil) }
        defer { task.cancel() }
        // Wait for this request to reach the fixture, including a flushed first
        // chunk in the body case. Exclude startup from cancellation latency.
        let ready = try await RequestEngine.execute(draft(path + "/ready"), environment: nil)
        XCTAssertEqual(ready.status, 204)
        let started = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Request was not cancelled while waiting for \(phase)")
        } catch is CancellationError {} catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        }
        XCTAssertLessThan(started.duration(to: .now), .seconds(3))
        let released = try await RequestEngine.execute(draft(path + "/release"), environment: nil)
        XCTAssertEqual(released.status, 204)
    }
    func testExactDownloadBudgetSucceedsForKnownUnknownAndChunkedLengths() async throws {
        let budget = try ResponseBudget(downloadBytes: 4096)
        for mode in ["bytes", "unknown", "chunked"] {
            let request = try draft("/\(mode)/4096")
            let exchange = try await RequestEngine.execute(
                request, environment: nil, budget: budget)
            XCTAssertEqual(exchange.body.count, 4096, mode)
        }
    }
    func testKnownUnknownAndChunkedOverflowNeverReturnsPartialSuccess() async throws {
        let budget = try ResponseBudget(downloadBytes: 4096)
        for mode in ["bytes", "unknown", "chunked"] {
            let request = try draft("/\(mode)/4097")
            do {
                _ = try await RequestEngine.execute(request, environment: nil, budget: budget)
                XCTFail("Oversized \(mode) response was accepted")
            } catch RillError.responseTooLarge {}
        }
    }

    func testStructuredFormAndAuthMatchPreparedWireRequest() async throws {
        var request = try draft("/echo?existing=%2f")
        request.method = .POST
        request.bodyMode = .form
        request.formFields = [Field(name: "name", value: "a+b c")]
        request.auth = .apiKey
        request.apiKeyName = "X-Key"
        request.credential = "fixture-token"
        let exchange = try await RequestEngine.execute(request, environment: nil)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: exchange.body) as? [String: Any])
        XCTAssertEqual(object["method"] as? String, "POST")
        XCTAssertEqual(object["path"] as? String, "/echo?existing=%2f")
        let body = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(object["body"] as? String)))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "name=a%2Bb+c")
        let headers = try XCTUnwrap(object["headers"] as? [String: String])
        XCTAssertEqual(headers.first { $0.key.lowercased() == "x-key" }?.value, "fixture-token")
        XCTAssertEqual(exchange.preparedRequest?.bodyBytes, body.count)
        XCTAssertEqual(
            exchange.preparedRequest?.headers.first { $0.name.lowercased() == "x-key" }?.value,
            "[redacted]")
    }

    func testBinaryStreamReplaysOnSameOriginRedirectAndStopsAtCrossOrigin() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let payload = Data(repeating: 42, count: 150_000)
        try payload.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var request = try draft("/redirect-same")
        request.method = .POST
        request.bodyMode = .binary
        request.binaryFile = try UploadFileReference.capture(file)
        let exchange = try await RequestEngine.execute(request, environment: nil)
        XCTAssertEqual(exchange.status, 200)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: exchange.body) as? [String: Any])
        XCTAssertEqual(Data(base64Encoded: try XCTUnwrap(object["body"] as? String)), payload)
        XCTAssertTrue(exchange.url.hasSuffix("/echo"))
        request.url = try draft("/redirect-cross").url
        let redirect = try await RequestEngine.execute(request, environment: nil)
        XCTAssertEqual(redirect.status, 307)
    }
    func testMultipartWireBoundaryAndFileBytes() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0, 255, 13, 10]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var request = try draft("/echo")
        request.method = .POST
        request.bodyMode = .multipart
        var part = MultipartPart()
        part.name = "file"
        part.kind = .file
        part.file = try UploadFileReference.capture(file)
        part.filename = "fixture.bin"
        part.contentType = "application/octet-stream"
        request.multipartParts = [part]
        let exchange = try await RequestEngine.execute(request, environment: nil)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: exchange.body) as? [String: Any])
        let data = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(object["body"] as? String)))
        let headers = try XCTUnwrap(object["headers"] as? [String: String])
        let type = try XCTUnwrap(headers.first { $0.key.lowercased() == "content-type" }?.value)
        let boundary = try XCTUnwrap(type.components(separatedBy: "boundary=").last)
        XCTAssertTrue(data.starts(with: Data(("--" + boundary + "\r\n").utf8)))
        XCTAssertNotNil(data.range(of: Data([0, 255, 13, 10])))
        XCTAssertEqual(exchange.preparedRequest?.bodyBytes, data.count)
    }

    func testDecompressedBytesRespectDownloadAndIndependentPreviewLimits() async throws {
        let budget = try ResponseBudget(downloadBytes: 4096, previewBytes: 128)
        let exact = try await RequestEngine.execute(
            draft("/gzip/4096"), environment: nil, budget: budget)
        XCTAssertEqual(exact.body.count, 4096)
        XCTAssertTrue(exact.previewIsTruncated)
        XCTAssertEqual(exact.previewText(pretty: false).count, 128)
        XCTAssertEqual(exact.events?.count, 3)
        do {
            _ = try await RequestEngine.execute(
                draft("/gzip/4097"), environment: nil, budget: budget)
            XCTFail("Decompression exceeded budget")
        } catch RillError.responseTooLarge {}
    }
    func testTimeoutDiffersFromCancellationAndChunkedBodyCancels() async throws {
        var timeout = try draft("/slow")
        timeout.timeout = 1
        do {
            _ = try await RequestEngine.execute(timeout, environment: nil)
            XCTFail("Stalled headers did not time out")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        try await checkCancellation(whileWaitingFor: "chunks")
    }

}
