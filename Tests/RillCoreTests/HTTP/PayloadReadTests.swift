import CryptoKit
import XCTest

@testable import RillCore

@MainActor final class PayloadReadTests: XCTestCase {
    private func draft(_ method: HTTPMethod = .GET, _ path: String = "/echo") throws -> RequestDraft
    {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("Run scripts/test.sh for local transport tests.")
        }
        var item = RequestDraft()
        item.url = base + path
        item.method = method
        item.body = "π / hello"
        item.bodyMode = .text
        item.timeout = 3
        return item
    }

    func testSavedGETAndHEADPreserveEmptyAbsentAndActualPayloads() async throws {
        for value in [nil, "", "hello π"] {
            var workspace = Workspace()
            var item = try draft(.HEAD)
            item.bodyMode = value == nil ? RequestBodyMode.none : .text
            item.body = value ?? "inactive"
            workspace.requests = [item]
            var saved = try WorkspaceFile.decode(WorkspaceFile.encode(workspace)).requests[0]
            let answer = try await RequestEngine.execute(saved, environment: nil)
            XCTAssertTrue(answer.body.isEmpty)
            let length = answer.headers.first { $0.name.lowercased() == "x-received-length" }
            XCTAssertEqual(length?.value, value.map { String($0.utf8.count) } ?? "absent")
            let digest = SHA256.hash(data: Data((value ?? "").utf8)).map {
                String(format: "%02x", $0)
            }.joined()
            XCTAssertEqual(
                answer.headers.first { $0.name.lowercased() == "x-received-bytes" }?.value, digest)
            saved.method = .GET
            saved.expectedStatus = "200"
            let get = try await RequestEngine.execute(saved, environment: nil)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: get.body) as? [String: Any])
            XCTAssertEqual(json["method"] as? String, "GET")
            XCTAssertEqual(json["body"] as? String, Data((value ?? "").utf8).base64EncodedString())
            let fields = try XCTUnwrap(json["headers"] as? [String: String])
            XCTAssertEqual(fields["Content-Length"], value.map { String($0.utf8.count) })
            XCTAssertTrue(get.checks.first?.passed == true)
        }
    }

    func testRedirectReplayCookieIsolationAndBoundedChunking() async throws {
        var item = try draft(.GET, "/echo/payload-redirect")
        let result = try await RequestEngine.execute(item, environment: nil, cookieJar: CookieJar())
        XCTAssertEqual(result.status, 200)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: result.body) as? [String: Any])
        XCTAssertEqual(json["body"] as? String, Data(item.body.utf8).base64EncodedString())
        XCTAssertEqual((json["headers"] as? [String: String])?["Cookie"], "payload=yes")
        item = try draft(.GET, "/echo/payload-other")
        let other = try await RequestEngine.execute(item, environment: nil)
        XCTAssertEqual(other.status, 307)
        item = try draft(.GET, "/chunked/125")
        let chunked = try await RequestEngine.execute(item, environment: nil)
        XCTAssertEqual(chunked.body.count, 125)
        do {
            _ = try await RequestEngine.execute(
                item, environment: nil, budget: ResponseBudget(downloadBytes: 124))
            XCTFail("Oversize response was accepted")
        } catch RillError.responseTooLarge {}
    }

    func testFrozenFileAndFormBodiesAndDownload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data(repeating: 0xaf, count: 100001)
        let file = root.appendingPathComponent("input")
        try data.write(to: file)
        var item = try draft()
        item.bodyMode = .binary
        item.binaryFile = try UploadFileReference.capture(file)
        let output = root.appendingPathComponent("capture")
        _ = try await RequestEngine.download(item, environment: nil, to: output)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any])
        XCTAssertEqual(json["body"] as? String, data.base64EncodedString())
        item.bodyMode = .form
        item.formFields = [Field(name: "name", value: "a b")]
        let answer = try await RequestEngine.execute(item, environment: nil)
        let decoded = try XCTUnwrap(
            JSONSerialization.jsonObject(with: answer.body) as? [String: Any])
        XCTAssertEqual(decoded["body"] as? String, Data("name=a+b".utf8).base64EncodedString())
    }

    func testResumeRequiresValidatedResponseAndRejectsUnexpectedCoding() async throws {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        let prior = Data("first-".utf8)
        try prior.write(to: target)
        defer { try? FileManager.default.removeItem(at: target) }
        for suffix in ["204", "205", "coding"] {
            let request = try draft(.GET, "/payload-" + suffix)
            do {
                _ = try await RequestEngine.download(
                    request, environment: nil, to: target, resumeETag: "\"fixture\"")
                XCTFail("Unsafe replacement")
            } catch ResponseDownloadError.invalidResumeResponse where suffix != "coding" {
            } catch let error as URLError
                where error.code == .cannotDecodeContentData && suffix == "coding"
            {}
            XCTAssertEqual(try Data(contentsOf: target), prior)
        }
        let resumed = try await RequestEngine.download(
            draft(.GET, "/resume"), environment: nil, to: target, resumeETag: "\"fixture\"")
        XCTAssertEqual(resumed.status, 206)
        XCTAssertGreaterThan(resumed.bodyBytes, prior.count)
    }

    func testRejectsMismatchedAuthorityAndAmbiguousFraming() async throws {
        for (name, value) in [
            ("Host", "other.test"), ("Content-Length", "321"), ("Transfer-Encoding", "chunked"),
        ] {
            var request = try draft()
            request.headers = [Field(name: name, value: value)]
            do {
                _ = try await RequestEngine.execute(request, environment: nil)
                XCTFail("Unsupported override reached the server")
            } catch is RillError {}
        }
    }

    func testCustomTrustAndClientCertificateGET() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["RILL_TEST_TLS_DIR"], let base = env["RILL_TEST_MTLS_URL"] else {
            throw XCTSkip("TLS fixtures required")
        }
        func file(_ name: String) throws -> Data {
            try Data(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(name))
        }
        let config = try FileTLSConfiguration(
            caCertificates: file("ca.pem"), clientCertificate: file("client.pem"),
            clientKey: file("client.key"), clientOrigin: base)
        var item = try draft()
        item.url = base + "/payload"
        let answer = try await RequestEngine.execute(item, environment: nil, fileTLS: config)
        XCTAssertEqual(answer.body, Data(item.body.utf8))
    }
}
