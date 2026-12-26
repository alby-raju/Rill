import Foundation
import XCTest

@testable import RillCore

final class CompleteRequestSnapshotTests: XCTestCase {
    private var request: RequestDraft {
        var draft = RequestDraft()
        draft.url = "https://example.test:8443/api/submit?name=John%20Smith#local"
        draft.method = .POST
        return draft
    }
    private func temporaryFile(_ data: Data) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file, options: .withoutOverwriting)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    func testConsentSnapshotResolvesOnlyOnceAndKeepsLiveMasking() throws {
        var draft = request
        draft.auth = .bearer
        draft.credential = "{{secret:service}}"
        draft.body = "input={{value}}"
        var environment = Environment(name: "synthetic")
        var field = Field(name: "value", value: "private-value")
        field.isMasked = true
        environment.variables = [field]
        let masked = try LiveRequestRepresentation(
            draft, environment: environment, representation: .http, revealValues: true)
        XCTAssertFalse(masked.text.contains("private-"))
        XCTAssertThrowsError(try CompleteRequestSnapshot(draft, environment: environment))
        let cookies = CookieJar()
        cookies.store(
            try XCTUnwrap(
                HTTPCookie(properties: [
                    .name: "a", .value: "private-cookie", .path: "/api", .domain: "example.test",
                ])))
        cookies.store(
            try XCTUnwrap(
                HTTPCookie(properties: [
                    .name: "b", .value: "other-cookie", .path: "/other", .domain: "example.test",
                ])))
        let snapshot = try CompleteRequestSnapshot(
            draft, environment: environment,
            secrets: NamedSecretResolver(
                catalog: [], processEnvironment: ["RILL_SECRET_SERVICE": "private-token"]),
            cookies: cookies)
        cookies.removeAll()
        let message = try snapshot.page(.http)
        XCTAssertEqual(snapshot.startLine, "POST /api/submit?name=John%20Smith HTTP/1.1")
        XCTAssertTrue(message.text.contains("Host: example.test:8443"))
        XCTAssertTrue(message.text.contains("Bearer private-token"))
        XCTAssertTrue(message.text.contains("a=private-cookie"))
        XCTAssertFalse(message.text.contains("other-cookie"))
        XCTAssertTrue(message.text.hasSuffix("input=private-value"))
        XCTAssertEqual(snapshot.message, Data(message.text.utf8))
        XCTAssertFalse(snapshot.url.contains("#local"))
        XCTAssertTrue(try snapshot.page(.command(.curl)).text.contains("private-cookie"))
    }

    func testMultipartUsesOneBoundaryAndExactFileBytesAcrossViews() throws {
        let payload = Data([0, 1, 255, 0, 37])
        let file = try temporaryFile(payload)
        var part = MultipartPart()
        part.kind = .file
        part.name = "attachment"
        part.file = try UploadFileReference.capture(file)
        part.filename = "opaque.bin"
        var text = MultipartPart()
        text.name = "name"
        text.value = "alpha"
        var draft = request
        draft.bodyMode = .multipart
        draft.multipartParts = [text, part]
        let frozen = try CompleteRequestSnapshot(draft, environment: nil)
        try Data("changed".utf8).write(to: file)
        XCTAssertThrowsError(try CompleteRequestSnapshot(draft, environment: nil))
        let body = try XCTUnwrap(frozen.body)
        let boundary = try XCTUnwrap(
            String(decoding: body.prefix(46), as: UTF8.self).split(separator: "\r\n").first)
        XCTAssertTrue(frozen.headers.contains("boundary=" + boundary.dropFirst(2)))
        XCTAssertTrue(frozen.headers.contains("Content-Length: \(body.count)"))
        XCTAssertNotNil(body.range(of: payload))
        XCTAssertNotNil(body.range(of: Data("alpha".utf8)))
        XCTAssertEqual(frozen.message, Data(frozen.head.utf8) + body)
        let preview = try frozen.page(.body)
        XCTAssertTrue(preview.encoded)
        XCTAssertEqual(Data(base64Encoded: preview.text, options: .ignoreUnknownCharacters), body)
        for target in CommandTarget.allCases {
            let command = try frozen.page(.command(target)).text
            XCTAssertTrue(command.contains(body.base64EncodedString()))
            XCTAssertTrue(command.contains("/usr/bin/base64 -D"))
            XCTAssertFalse(command.contains("--ignore-stdin"))
        }
        for target in ClientTarget.allCases {
            XCTAssertFalse(try frozen.page(.client(target)).text.isEmpty)
        }
        let saved = try temporaryFile(Data())
        try MessageExport.write(frozen.message, to: saved)
        XCTAssertEqual(try Data(contentsOf: saved), frozen.message)
        let attributes = try FileManager.default.attributesOfItem(atPath: saved.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testAllLargeBinaryPagesRoundTripWithoutRereadingUpload() throws {
        let data = Data(repeating: 0xfe, count: 2 * 1024 * 1024 + 1)
        let file = try temporaryFile(data)
        var draft = request
        draft.bodyMode = .binary
        draft.binaryFile = try UploadFileReference.capture(file)
        let frozen = try CompleteRequestSnapshot(draft, environment: nil)
        try FileManager.default.removeItem(at: file)
        let pages = try frozen.page(.body).pages
        XCTAssertGreaterThan(pages, 1)
        var content = Data()
        for index in 0..<pages {
            let page = try frozen.page(.body, index: index)
            content += try XCTUnwrap(
                Data(base64Encoded: page.text, options: .ignoreUnknownCharacters))
        }
        XCTAssertEqual(content, data)
        XCTAssertThrowsError(try frozen.page(.body, index: pages))
        XCTAssertThrowsError(try frozen.page(.command(.curl)))
    }
}
