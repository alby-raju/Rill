import Network
import Security
import XCTest

@testable import RillCore

@MainActor final class TLSFailureTests: XCTestCase {
    private func fixture(_ key: String) throws -> String {
        try XCTUnwrap(ProcessInfo.processInfo.environment[key])
    }

    private func cli(_ args: [String]) async throws -> ProcessRunResult {
        let binary = URL(fileURLWithPath: try fixture("RILL_TEST_CLI_PATH"))
        return try await BoundedProcess.run(executable: binary, arguments: args)
    }

    func testOnlyTypedTLSErrorsSupplyGuidance() {
        let cases: [(Error, TLSFailure)] = [
            (URLError(.serverCertificateHasUnknownRoot), .serverTrust),
            (TLSFailure.oauthServerTrust, .oauthServerTrust),
            (URLError(.serverCertificateHasBadDate), .certificateDate),
            (URLError(.serverCertificateNotYetValid), .certificateNotYetValid),
            (URLError(.clientCertificateRequired), .clientCertificateRequired),
            (URLError(.clientCertificateRejected), .clientCertificateRejected),
            (URLError(.secureConnectionFailed), .handshake),
            (TLSError.unavailableIdentity, .identityUnavailable),
            (FileTLSError.invalidOrigin, .identityUnavailable),
            (NWError.tls(errSSLHostNameMismatch), .hostnameMismatch),
            (NWError.tls(errSSLCertExpired), .certificateDate),
            (NWError.tls(errSSLCertNotYetValid), .certificateNotYetValid),
            (NWError.tls(errSSLUnknownRootCert), .serverTrust),
        ]
        for (error, expected) in cases {
            XCTAssertEqual(TLSFailure.classify(error), expected)
            XCTAssertEqual(RunFailureKind.classify(error), .tls)
            XCTAssertFalse(expected.message.contains("--insecure"))
        }
        let unrelated = NSError(
            domain: "other", code: Int(errSecHostNameMismatch),
            userInfo: [NSLocalizedDescriptionKey: "serverCertificateHasBadDate"])
        for error in [
            URLError(.cannotConnectToHost, userInfo: [NSUnderlyingErrorKey: unrelated]),
            URLError(.cancelled), URLError(.timedOut), URLError(.notConnectedToInternet),
        ] {
            XCTAssertNil(TLSFailure.classify(error))
            XCTAssertNotEqual(RunFailureKind.classify(error), .tls)
        }
        XCTAssertNil(TLSFailure.classify(unrelated))
        let failure = URLError(
            .serverCertificateUntrusted, userInfo: [NSUnderlyingErrorKey: unrelated])
        XCTAssertEqual(TLSFailure.classify(failure), .serverTrust)
    }

    func testNetworkCertificateAlertsDistinguishClientRejectionFromServerTrust() {
        let rejections: [OSStatus] = [
            errSSLPeerBadCert, errSSLPeerUnsupportedCert, errSSLPeerCertRevoked,
            errSSLPeerCertExpired, errSSLPeerCertUnknown, errSSLPeerUnknownCA,
        ]
        for status in rejections {
            XCTAssertEqual(TLSFailure.classify(NWError.tls(status)), .clientCertificateRejected)
            XCTAssertNil(TLSFailure.serverFailure(status))
        }
        XCTAssertEqual(
            TLSFailure.classify(NWError.tls(errSSLCertificateRequired)), .clientCertificateRequired)
        XCTAssertEqual(TLSFailure.certificateFailure(errSSLCertExpired), .certificateDate)
        XCTAssertEqual(TLSFailure.certificateFailure(errSSLUnknownRootCert), .serverTrust)
        let ambiguous: [OSStatus] = [
            errSSLPeerHandshakeFail, errSSLPeerAccessDenied, errSSLTransportReset,
        ]
        for status in ambiguous {
            XCTAssertNil(TLSFailure.certificateFailure(status))
            XCTAssertEqual(TLSFailure.classify(NWError.tls(status)), .handshake)
        }
    }

    func testRunKeepsOnlyTheAllowlistedReasonAcrossRetriesAndReports() async throws {
        var config = RunConfiguration()
        config.retries = 1
        let request = RequestDraft()
        let report = try await CollectionRunner.run(
            requests: [request], environment: nil, configuration: config,
            executor: { _, _ in
                let cause = NSError(
                    domain: NSOSStatusErrorDomain, code: Int(errSecCertificateExpired),
                    userInfo: [NSLocalizedDescriptionKey: "private-certificate-subject"])
                throw URLError(
                    .serverCertificateUntrusted,
                    userInfo: [
                        NSUnderlyingErrorKey: cause,
                        NSURLErrorFailingURLStringErrorKey: "https://private-host/token",
                    ])
            })
        XCTAssertEqual(report.outcomes.count, 2)
        XCTAssertTrue(
            report.outcomes.allSatisfy {
                $0.tlsFailure == .certificateDate && $0.failureKind == .tls
            })
        let console = RunConsole.render(report, requests: [request], title: "Example")
        XCTAssertTrue(console.contains(TLSFailure.certificateDate.message))
        XCTAssertFalse(console.contains("private-"))
        for format in RunReportFormat.allCases {
            for bytes in try RunReportExporter.files(report, format: format).values {
                let text = String(decoding: bytes, as: UTF8.self)
                XCTAssertFalse(text.contains("private-"))
                XCTAssertTrue(text.contains("certificateDate"))
            }
        }
    }

    func testRequestExplainsTrustHostnameAndMissingIdentityWithoutEchoingInputs() async throws {
        let origin = try fixture("RILL_TEST_TLS_URL")
        let mtls = try fixture("RILL_TEST_MTLS_URL")
        let ca = try fixture("RILL_TEST_TLS_DIR") + "/ca.pem"
        let mismatch = origin.replacingOccurrences(of: "localhost", with: "127.0.0.1")
        let cases: [(String, [String], TLSFailure)] = [
            (origin, [], .serverTrust),
            (mismatch, ["--ca-cert", ca], .hostnameMismatch),
            (mismatch, ["--ca-cert", ca, "--data", "private-body"], .hostnameMismatch),
            (mtls, ["--ca-cert", ca], .clientCertificateRequired),
        ]
        for (server, options, expected) in cases {
            let result = try await cli(
                [
                    "request", "GET", server + "/private-path?token=private-query",
                    "--header", "Authorization: Bearer private-value", "--timeout", "5", "--json",
                ]
                    + options)
            XCTAssertEqual(result.status, 3)
            XCTAssertTrue(result.output.isEmpty)
            let error = String(decoding: result.diagnostics, as: UTF8.self)
            XCTAssertTrue(error.contains(expected.message), error)
            for value in [server, ca, "private-", "RillFixtureRoot", "BEGIN CERTIFICATE"] {
                XCTAssertFalse(error.contains(value))
            }
        }
    }

    func testSavedAndFileRunsReportTLSFailuresInTextAndJSON() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var request = RequestDraft()
        request.name = "Sample"
        request.url = try fixture("RILL_TEST_TLS_URL") + "/private-path"
        workspace.requests = [request]
        try WorkspaceFile.save(workspace, to: source)
        for (number, command) in [
            ["run-request", request.id.uuidString, "--workspace", source.path, "--detail"],
            ["run", source.path, "--format", "native", "--json", "--github-annotations"],
        ].enumerated() {
            let destination = folder.appendingPathComponent("report-\(number).json")
            let result = try await cli(command + ["--report", destination.path])
            XCTAssertEqual(result.status, 3)
            let output = String(decoding: result.output, as: UTF8.self)
            if number == 0 {
                XCTAssertTrue(output.contains(TLSFailure.serverTrust.message), output)
            } else {
                let summary = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: result.output) as? [String: Any])
                XCTAssertEqual(summary["passed"] as? Bool, false)
            }
            let error = String(decoding: result.diagnostics, as: UTF8.self)
            XCTAssertTrue(error.contains(TLSFailure.serverTrust.message), error)
            if number == 1 { XCTAssertTrue(error.contains("tlsFailure=serverTrust")) }
            let data = try Data(contentsOf: destination)
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let rows = try XCTUnwrap(report["outcomes"] as? [[String: Any]])
            XCTAssertEqual(rows.first?["failureKind"] as? String, "tls")
            XCTAssertEqual(rows.first?["tlsFailure"] as? String, "serverTrust")
            XCTAssertFalse(
                (output + error + String(decoding: data, as: UTF8.self)).contains("private-path"))
        }
    }

    func testTerminalTrustHintUsesItsOwnOptionsAndHonorsDoubleQuiet() async throws {
        let url = try fixture("RILL_TEST_TLS_URL") + "/private-path"
        let args = ["https", "--no-config", "--ignore-stdin", "--ignore-netrc", url]
        let failed = try await cli(args)
        XCTAssertEqual(failed.status, 1)
        let error = String(decoding: failed.diagnostics, as: UTF8.self)
        XCTAssertTrue(error.contains("--verify CA_FILE"), error)
        XCTAssertFalse(error.contains("private-path"))
        let silent = try await cli(args + ["--quiet", "--quiet"])
        XCTAssertEqual(silent.status, 1)
        XCTAssertTrue(silent.diagnostics.isEmpty)
    }
}
