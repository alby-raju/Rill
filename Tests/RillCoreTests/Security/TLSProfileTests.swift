import Security
import Synchronization
import XCTest

@testable import RillCore

private struct FixtureTLSIdentity: TLSIdentityProvider, @unchecked Sendable {
    let value: SecIdentity
    func identity(for reference: Data) throws -> SecIdentity { value }
}

private struct MissingTLSIdentity: TLSIdentityProvider {
    func identity(for reference: Data) throws -> SecIdentity { throw TLSError.unavailableIdentity }
}

@MainActor final class TLSProfileTests: XCTestCase {
    private func directory() throws -> URL {
        URL(
            fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_TLS_DIR"])
        )
    }
    private func profile() throws -> TLSProfile {
        var profile = TLSProfile()
        profile.name = "Fixture trust"
        profile.mode = .custom
        profile.includeSystemRoots = false
        profile.anchors = [try Data(contentsOf: directory().appendingPathComponent("ca.der"))]
        return profile
    }
    private func draft(_ key: String = "RILL_TEST_TLS_URL") throws -> RequestDraft {
        var draft = RequestDraft()
        draft.url = try XCTUnwrap(ProcessInfo.processInfo.environment[key]) + "/json"
        return draft
    }

    func testWorkbenchSendIgnoresInsecureProfileOnlyForEffectiveHTTP() async throws {
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"])
        var profile = TLSProfile()
        profile.mode = .insecure
        var request = RequestDraft()
        request.method = .POST
        request.tlsProfileID = profile.id
        for address in [base + "/health", "{{base}}/health"] {
            request.url = address
            let result = try await WorkflowEngine.execute(
                request, variables: ["base": base], tlsProfiles: [profile], recordEvidence: true,
                approveInsecureTLS: { _, _ in
                    XCTFail("Plain HTTP must never ask for a TLS exception")
                    return false
                })
            XCTAssertEqual(result.exchange.status, 200)
            XCTAssertEqual(result.exchange.preparedRequest?.tlsPolicy, TLSMode.system.rawValue)
            let echo = try XCTUnwrap(
                JSONSerialization.jsonObject(with: result.exchange.body) as? [String: Any])
            XCTAssertEqual(echo["method"] as? String, "POST")
            XCTAssertEqual(echo["path"] as? String, "/health")
        }
    }

    func testNoninteractiveIdentityFailurePrecedesCredentialExpansion() async throws {
        var profile = TLSProfile()
        profile.requiresClientIdentity = true
        profile.identityReference = Data([1])
        var request = RequestDraft()
        request.tlsProfileID = profile.id
        request.url = "https://example.invalid/{{secret:unavailable}}"
        for mode in [TLSMode.system, .insecure] {
            profile.mode = mode
            do {
                _ = try await RequestEngine.execute(
                    request, environment: nil, tlsProfiles: [profile],
                    identities: MissingTLSIdentity())
                XCTFail("An unavailable client identity must stop the request")
            } catch TLSError.unavailableIdentity {}
        }
    }

    func testWorkbenchSendReviewsFrozenHTTPSOriginBeforeEachDispatch() async throws {
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_TLS_URL"])
        var profile = TLSProfile()
        profile.name = "Test"
        profile.mode = .insecure
        var request = try draft("RILL_TEST_BASE_URL")
        request.tlsProfileID = profile.id
        var hook = RequestHook()
        hook.enabled = true
        hook.source = #"[{"op":"url","value":"{{base}}/private?token=private"}]"#
        request.preHook = hook
        let events = Mutex([String]())
        for allow in [false, true, false] {
            do {
                let result = try await HTTPDispatch.$observer.withValue({ _ in
                    events.withLock { $0.append("sent") }
                }) {
                    try await WorkflowEngine.execute(
                        request, variables: ["base": base], tlsProfiles: [profile],
                        recordEvidence: true,
                        approveInsecureTLS: { name, origin in
                            events.withLock { $0.append(name + " " + origin) }
                            return allow
                        })
                }
                XCTAssertTrue(allow)
                XCTAssertEqual(result.exchange.status, 200)
                XCTAssertEqual(
                    result.exchange.preparedRequest?.tlsPolicy, TLSMode.insecure.rawValue)
            } catch is CancellationError {
                XCTAssertFalse(allow)
            }
        }
        let prompt = "Test " + base
        XCTAssertEqual(events.withLock { $0 }, [prompt, prompt, "sent", prompt])
    }

    func testWorkbenchSendRejectsApprovalAfterCancellation() async throws {
        var profile = TLSProfile()
        profile.mode = .insecure
        var request = try draft()
        request.tlsProfileID = profile.id
        let prompts = Mutex(0)
        let task = Task {
            try await HTTPDispatch.$observer.withValue({ _ in
                XCTFail("A cancelled confirmation reached transport dispatch")
            }) {
                try await WorkflowEngine.execute(
                    request, variables: [:], tlsProfiles: [profile],
                    approveInsecureTLS: { _, _ in
                        prompts.withLock { $0 += 1 }
                        withUnsafeCurrentTask { $0?.cancel() }
                        return true
                    })
            }
        }
        do {
            _ = try await task.value
            XCTFail("A late approval resumed a cancelled request")
        } catch is CancellationError {}
        XCTAssertEqual(prompts.withLock { $0 }, 1)
    }

    func testPlainHTTPRedirectCannotAdoptHTTPSOnTheSameHostAndPort() throws {
        let start = try XCTUnwrap(URL(string: "http://localhost:18749/health"))
        let target = try XCTUnwrap(URL(string: "https://localhost:18749/health"))
        let redirect = try XCTUnwrap(
            HTTPURLResponse(
                url: start, statusCode: 307, httpVersion: nil,
                headerFields: ["Location": target.absoluteString]))
        let delegate = HTTPTransportDelegate(
            prepared: PreparedHTTPRequest(request: URLRequest(url: start)), profile: nil,
            identity: nil)
        let task = URLSession.shared.dataTask(with: start)
        defer { task.cancel() }
        let refused = Mutex(false)
        delegate.urlSession(
            .shared, task: task, willPerformHTTPRedirection: redirect,
            newRequest: URLRequest(url: target)
        ) { next in
            refused.withLock { $0 = next == nil }
        }
        XCTAssertTrue(refused.withLock { $0 })
    }
    func testRetryTargetOnlyExposesTheHTTPSOriginOfACertificateFailure() throws {
        func failure(_ code: URLError.Code, _ address: String) throws -> URLError {
            URLError(
                code, userInfo: [NSURLErrorFailingURLErrorKey: try XCTUnwrap(URL(string: address))])
        }
        let address = "https://INTERNAL.test:8443/private?key=example#fragment"
        let target = try XCTUnwrap(
            TLSRetryTarget(error: failure(.serverCertificateHasUnknownRoot, address)))
        XCTAssertEqual(target.displayOrigin, "https://internal.test:8443")
        for code in [
            URLError.Code.secureConnectionFailed, .timedOut, .clientCertificateRequired,
            .clientCertificateRejected, .cancelled,
        ] {
            XCTAssertNil(TLSRetryTarget(error: try failure(code, address)))
        }
        XCTAssertNil(TLSRetryTarget(error: URLError(.serverCertificateUntrusted)))
        for invalid in [
            "http://internal.test", "https://user:secret@internal.test", "https://internal.test:0",
        ] {
            XCTAssertNil(TLSRetryTarget(error: try failure(.serverCertificateUntrusted, invalid)))
        }
        let proxy = URLProtectionSpace(
            proxyHost: "internal.test", port: 8443, type: NSURLProtectionSpaceHTTPSProxy,
            realm: nil, authenticationMethod: NSURLAuthenticationMethodServerTrust)
        XCTAssertFalse(FileTLSConfiguration.matches(proxy, url: URL(string: address)))
    }

    func testCertificateRetryIsOneShotAndDoesNotChangeNormalSends() async throws {
        let request = try draft()
        func rejected() async throws -> TLSRetryTarget {
            do {
                _ = try await WorkflowEngine.execute(request, variables: [:])
            } catch {
                return try XCTUnwrap(TLSRetryTarget(error: error))
            }
            XCTFail("Normal send accepted an untrusted certificate")
            throw FileTLSError.invalidOptions
        }
        let target = try await rejected()
        XCTAssertEqual(
            target.displayOrigin, ProcessInfo.processInfo.environment["RILL_TEST_TLS_URL"])
        let config = try target.configuration()
        let retry = try await WorkflowEngine.execute(request, variables: [:], fileTLS: config)
        XCTAssertEqual(retry.exchange.status, 200)
        XCTAssertEqual(retry.exchange.preparedRequest?.tlsPolicy, TLSMode.insecure.rawValue)
        do {
            _ = try await WorkflowEngine.execute(request, variables: [:], fileTLS: config)
            XCTFail("Retry was reusable")
        } catch FileTLSError.invalidOptions {}
        _ = try await rejected()
    }

    func testTrustOverridesOnlyApplyToThePreparedHTTPSAuthority() throws {
        let address = try XCTUnwrap(URL(string: "https://service.test:8443/path"))
        let request = PreparedHTTPRequest(request: URLRequest(url: address))
        func origin(host: String, port: Int) -> URLProtectionSpace {
            URLProtectionSpace(
                host: host, port: port, protocol: "https", realm: nil,
                authenticationMethod: NSURLAuthenticationMethodServerTrust)
        }
        let proxy = URLProtectionSpace(
            proxyHost: "service.test", port: 8443, type: NSURLProtectionSpaceHTTPSProxy,
            realm: nil, authenticationMethod: NSURLAuthenticationMethodServerTrust)
        for mode in TLSMode.allCases {
            var profile = TLSProfile()
            profile.mode = mode
            let delegate = HTTPTransportDelegate(
                prepared: request, profile: profile, identity: nil)
            XCTAssertEqual(
                delegate.trustOverride(for: origin(host: "SERVICE.test", port: 8443)),
                mode == .system ? nil : profile)
            XCTAssertNil(delegate.trustOverride(for: proxy))
            XCTAssertNil(delegate.trustOverride(for: origin(host: "service.test", port: 443)))
            XCTAssertNil(delegate.trustOverride(for: origin(host: "other.test", port: 8443)))
        }
    }

    func testCertificateRetryWithGETPayload() async throws {
        var request = try draft()
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_TLS_URL"])
        request.url = base + "/payload"
        request.timeout = 3
        request.bodyMode = .text
        request.body = "sample"
        do {
            _ = try await WorkflowEngine.execute(request, variables: [:])
            XCTFail("Untrusted certificate accepted")
        } catch {
            let target = try XCTUnwrap(TLSRetryTarget(error: error), "\(error)")
            XCTAssertEqual(target.displayOrigin, base)
            let result = try await WorkflowEngine.execute(
                request, variables: [:], fileTLS: target.configuration())
            XCTAssertEqual(result.exchange.body, Data(request.body.utf8))
        }
    }

    func testCertificateRetryStopsBeforeEvenASameOriginRedirect() async throws {
        var request = try draft()
        request.url =
            try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_TLS_URL"])
            + "/redirect-same"
        let failure = URLError(
            .serverCertificateUntrusted,
            userInfo: [NSURLErrorFailingURLErrorKey: try XCTUnwrap(URL(string: request.url))])
        let target = try XCTUnwrap(TLSRetryTarget(error: failure))
        let result = try await WorkflowEngine.execute(
            request, variables: [:], fileTLS: target.configuration())
        XCTAssertEqual(result.exchange.status, 302)
    }

    func testCertificateRetryChecksEffectiveOriginAndRefusesSavedProfiles() async throws {
        var request = try draft()
        let url = try XCTUnwrap(URL(string: request.url))
        let failure = URLError(
            .serverCertificateUntrusted, userInfo: [NSURLErrorFailingURLErrorKey: url])
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_TLS_URL"])
        var hook = RequestHook()
        hook.enabled = true
        hook.source = #"[{"op":"url","value":"{{base}}/json"}]"#
        request.preHook = hook
        for changed in [
            base.replacingOccurrences(of: "localhost", with: "127.0.0.1"),
            base.replacingOccurrences(of: "https:", with: "http:"),
            try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_MTLS_URL"]),
        ] {
            let target = try XCTUnwrap(TLSRetryTarget(error: failure))
            do {
                _ = try await WorkflowEngine.execute(
                    request, variables: ["base": changed], fileTLS: target.configuration())
                XCTFail("Approval followed a changed destination")
            } catch FileTLSError.invalidOrigin {}
        }
        let target = try XCTUnwrap(TLSRetryTarget(error: failure))
        let profile = try profile()
        request.tlsProfileID = profile.id
        do {
            _ = try await WorkflowEngine.execute(
                request, variables: ["base": base], tlsProfiles: [profile],
                fileTLS: target.configuration())
            XCTFail("Retry overrode a saved TLS profile")
        } catch FileTLSError.invalidOptions {}
    }

    func testCustomTrustSucceedsWithoutChangingSystemTrust() async throws {
        var request = try draft()
        do {
            _ = try await RequestEngine.execute(request, environment: nil)
            XCTFail("Untrusted certificate accepted by defaults")
        } catch {}
        let trust = try profile()
        request.tlsProfileID = trust.id
        for _ in 0..<2 {
            let result = try await WorkflowEngine.execute(
                request, variables: [:], tlsProfiles: [trust],
                approveInsecureTLS: { _, _ in
                    XCTFail("A custom CA is not an insecure exception")
                    return false
                })
            XCTAssertEqual(result.exchange.status, 200)
        }
        request.tlsProfileID = nil
        do {
            _ = try await RequestEngine.execute(request, environment: nil)
            XCTFail("Custom trust changed system defaults")
        } catch {}
    }
    func testCertificateRetryCannotReadOrWriteWorkspaceCookies() async throws {
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_TLS_URL"])
        let jar = CookieJar()
        func retry(_ path: String) async throws -> Exchange {
            var request = RequestDraft()
            request.url = base + path
            let error = URLError(
                .serverCertificateUntrusted,
                userInfo: [NSURLErrorFailingURLErrorKey: try XCTUnwrap(URL(string: request.url))])
            let target = try XCTUnwrap(TLSRetryTarget(error: error))
            return try await RequestEngine.execute(
                request, environment: nil, fileTLS: target.configuration(), cookieJar: jar)
        }

        _ = try await retry("/echo/secure-login")
        XCTAssertTrue(jar.cookies.isEmpty)
        var login = RequestDraft()
        login.url = base + "/echo/secure-login"
        let trust = try profile()
        login.tlsProfileID = trust.id
        _ = try await RequestEngine.execute(
            login, environment: nil, tlsProfiles: [trust], cookieJar: jar)
        XCTAssertEqual(jar.cookies.count, 1)
        let account = try await retry("/echo/account")
        let echo = try JSONDecoder().decode([String: [String: String]].self, from: account.body)
        let headers = try XCTUnwrap(echo["headers"])
        XCTAssertFalse(headers.keys.contains { $0.lowercased() == "cookie" })
        XCTAssertEqual(jar.cookies.count, 1)
    }

    func testSecureCookieReplaysOnlyOverHTTPSOnTheSameHost() async throws {
        let jar = CookieJar()
        let trust = try profile()
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_TLS_URL"])
        var login = RequestDraft()
        login.url = base + "/echo/secure-login"
        login.tlsProfileID = trust.id
        _ = try await WorkflowEngine.execute(
            login, variables: [:], tlsProfiles: [trust], cookieJar: jar)
        let secure = try XCTUnwrap(jar.cookies.first { $0.name == "private" })
        XCTAssertTrue(secure.isSecure)
        XCTAssertTrue(secure.isHTTPOnly)

        var account = RequestDraft()
        account.url = base + "/echo/account"
        account.tlsProfileID = trust.id
        let https = try XCTUnwrap(URL(string: account.url))
        XCTAssertEqual(jar.match(secure, for: https), .eligible)
        let encrypted = try await WorkflowEngine.execute(
            account, variables: [:], tlsProfiles: [trust], cookieJar: jar)
        let received = try JSONDecoder().decode(
            [String: [String: String]].self, from: encrypted.exchange.body)
        XCTAssertEqual(
            received["headers"]?.first { $0.key.lowercased() == "cookie" }?.value,
            "private=secret")

        let plainBase = try XCTUnwrap(ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"])
        var target = try XCTUnwrap(URLComponents(string: plainBase + "/echo/account"))
        target.host = https.host
        let http = try XCTUnwrap(target.url)
        XCTAssertEqual(jar.match(secure, for: http), .requiresHTTPS)
        var plain = RequestDraft()
        plain.url = http.absoluteString
        let cleartext = try await WorkflowEngine.execute(plain, variables: [:], cookieJar: jar)
        let echo = try XCTUnwrap(
            JSONSerialization.jsonObject(with: cleartext.exchange.body) as? [String: Any])
        let headers = try XCTUnwrap(echo["headers"] as? [String: String])
        XCTAssertNil(headers.first { $0.key.lowercased() == "cookie" })
    }

    func testCustomTrustStillRejectsHostnameMismatchAndInsecureIsExplicit() async throws {
        var request = try draft()
        request.url = request.url.replacingOccurrences(of: "localhost", with: "127.0.0.1")
        var trust = try profile()
        request.tlsProfileID = trust.id
        do {
            _ = try await RequestEngine.execute(request, environment: nil, tlsProfiles: [trust])
            XCTFail("Hostname mismatch accepted")
        } catch {}
        trust.mode = .insecure
        let exchange = try await RequestEngine.execute(
            request, environment: nil, tlsProfiles: [trust])
        XCTAssertEqual(exchange.status, 200)
    }
    func testMTLSRequiresIdentityAndUsesInMemoryFixtureWithoutKeychainImport() async throws {
        var request = try draft("RILL_TEST_MTLS_URL")
        var trust = try profile()
        request.tlsProfileID = trust.id
        do {
            _ = try await RequestEngine.execute(request, environment: nil, tlsProfiles: [trust])
            XCTFail("mTLS succeeded without identity")
        } catch {}
        guard #available(macOS 15, *) else {
            throw XCTSkip(
                "Memory-only identity fixture requires macOS 15; macOS 14 Keychain acceptance is manual."
            )
        }
        let data = try Data(contentsOf: directory().appendingPathComponent("client.p12"))
        var items: CFArray?
        XCTAssertEqual(
            SecPKCS12Import(
                data as CFData,
                [kSecImportExportPassphrase: "rill-fixture", kSecImportToMemoryOnly: true]
                    as CFDictionary, &items), errSecSuccess)
        let dictionaries = try XCTUnwrap(items as? [[String: Any]])
        let identity =
            try XCTUnwrap(dictionaries.first?[kSecImportItemIdentity as String]) as! SecIdentity
        trust.identityReference = Data("fixture-memory-identity".utf8)
        trust.requiresClientIdentity = true
        let exchange = try await RequestEngine.execute(
            request, environment: nil, tlsProfiles: [trust],
            identities: FixtureTLSIdentity(value: identity))
        XCTAssertEqual(exchange.status, 200)
    }
    func testPEMAndDERParsingBoundsAndMissingProfileOrIdentity() throws {
        let pem = try Data(contentsOf: directory().appendingPathComponent("ca.pem"))
        let der = try Data(contentsOf: directory().appendingPathComponent("ca.der"))
        XCTAssertEqual(try TLSProfiles.certificateData(pem), der)
        XCTAssertEqual(try TLSProfiles.certificateData(der), der)
        XCTAssertThrowsError(try TLSProfiles.certificateData(Data("not a certificate".utf8)))
        XCTAssertThrowsError(
            try TLSProfiles.certificateData(Data(repeating: 0, count: 1024 * 1024 + 1)))
        XCTAssertThrowsError(try TLSProfiles.selected(UUID(), from: []))
        var trust = TLSProfile()
        trust.requiresClientIdentity = true
        XCTAssertThrowsError(try TLSProfiles.selected(trust.id, from: [trust]))
    }
    func testImportRetainsTrustButRemapsProfileAndRequiresIdentityReselection() throws {
        var trust = try profile()
        trust.identityReference = Data("source-keychain-reference".utf8)
        trust.requiresClientIdentity = true
        var request = RequestDraft()
        request.tlsProfileID = trust.id
        var incoming = Workspace()
        incoming.requests = [request]
        incoming.tlsProfiles = [trust]
        let merged = try WorkspaceImport.merging(incoming, into: Workspace())
        XCTAssertNotEqual(merged.tlsProfiles![0].id, trust.id)
        XCTAssertEqual(merged.requests[0].tlsProfileID, merged.tlsProfiles![0].id)
        XCTAssertEqual(merged.tlsProfiles![0].anchors, trust.anchors)
        XCTAssertNil(merged.tlsProfiles![0].identityReference)
        XCTAssertTrue(merged.tlsProfiles![0].requiresClientIdentity)
        XCTAssertThrowsError(
            try TLSProfiles.selected(merged.requests[0].tlsProfileID, from: merged.tlsProfiles!))
    }
    func testMalformedPKCS12ImportDoesNotExposePassphrase() async {
        let manager = TLSIdentityManager()
        do {
            _ = try await manager.importPKCS12(Data("invalid".utf8), passphrase: "SEEDED_PASSWORD")
            XCTFail("Invalid identity accepted")
        } catch { XCTAssertFalse(error.localizedDescription.contains("SEEDED_PASSWORD")) }
    }
}
