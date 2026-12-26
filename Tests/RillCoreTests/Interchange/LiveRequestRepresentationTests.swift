import Foundation
import XCTest

@testable import RillCore

final class LiveRequestRepresentationTests: XCTestCase {
    private var draft: RequestDraft {
        var request = RequestDraft()
        request.method = .POST
        request.url = "https://example.test:8443/a%20b?q=private-query#fragment"
        request.headers = [
            Field(name: "X-App", value: "private-header"),
            Field(name: "Cookie", value: "private-cookie"),
        ]
        request.auth = .bearer
        request.credential = "private-token"
        request.body = #"{"data":"private-body"}"#
        return request
    }

    func testIllustrationsUseActualPreparedDataAndDefaultToMasking() throws {
        for target in [RequestRepresentation.http, .body, .command(.curl), .command(.httpie)] {
            let masked = try LiveRequestRepresentation(
                draft, environment: nil, representation: target)
            XCTAssertFalse(masked.text.contains("private-"))
            let visible = try LiveRequestRepresentation(
                draft, environment: nil, representation: target, revealValues: true)
            XCTAssertTrue(visible.text.contains("private-body"))
            XCTAssertFalse(visible.text.contains("private-token"))
            XCTAssertFalse(visible.text.contains("private-cookie"))
            if target != .body {
                XCTAssertTrue(visible.text.contains("private-query"))
                XCTAssertTrue(visible.text.contains("private-header"))
                XCTAssertFalse(visible.text.contains("#fragment"))
            }
            if target == .http {
                XCTAssertTrue(visible.text.hasPrefix("POST /a%20b?q=private-query HTTP/1.1\r\n"))
                XCTAssertTrue(visible.text.contains("Host: example.test:8443\r\n"))
                XCTAssertTrue(visible.text.hasSuffix("\r\n\r\n" + draft.body))
            }
        }
        for client in ClientTarget.allCases {
            let masked = try LiveRequestRepresentation(
                draft, environment: nil, representation: .client(client))
            XCTAssertFalse(masked.text.isEmpty)
            XCTAssertFalse(masked.text.contains("private-"))
        }
    }
    func testGraphQLPreviewsAndExportsIgnoreInactiveLargeUploads() throws {
        var request = RequestDraft()
        request.method = .POST
        request.url = "https://example.test/graphql"
        request.graphql = GraphQLConfiguration()
        let upload = UploadFileReference(
            path: "/missing/inactive.bin", byteCount: 16 * 1024 * 1024,
            modificationDate: Date(), fileID: 0)
        request.binaryFile = upload
        var part = MultipartPart()
        part.kind = .file
        part.name = "file"
        part.file = upload
        request.multipartParts = [part]
        for mode in [RequestBodyMode.binary, .multipart] {
            request.bodyMode = mode
            let frozen = try FrozenClientRequest.capture(request, environment: nil)
            XCTAssertEqual(frozen.body, try GraphQL.body(XCTUnwrap(request.graphql)))
            let preview = try LiveRequestRepresentation(
                request, environment: nil, representation: .http,
                revealValues: true)
            XCTAssertTrue(preview.text.contains("__typename"))
            XCTAssertFalse(preview.snapshot.deferredUpload)
            for target in CommandTarget.allCases {
                let command = try CommandGenerator.generate(
                    request, environment: nil, target: target)
                XCTAssertTrue(command.contains("__typename"))
                XCTAssertFalse(command.contains("inactive.bin"))
            }
        }
    }
    func testDeferredFilesAndNamedSecretsStayOffline() throws {
        var request = draft
        request.credential = "{{secret:missing}}"
        request.bodyMode = .multipart
        var part = MultipartPart()
        part.kind = .file
        part.name = "document"
        part.file = UploadFileReference(
            path: "/missing/fixture.txt", byteCount: 123, modificationDate: Date(), fileID: 0)
        request.multipartParts = [part]
        let result = try LiveRequestRepresentation(
            request, environment: nil, representation: .http, revealValues: true)
        XCTAssertTrue(result.snapshot.deferredSecrets)
        XCTAssertTrue(result.snapshot.deferredUpload)
        XCTAssertTrue(result.text.contains("[file · 123 bytes]"))
        XCTAssertFalse(result.text.contains("/missing/"))
        XCTAssertFalse(result.text.contains("private-cookie"))
        XCTAssertFalse(result.text.contains("missing"))
    }
    func testAPIKeysStayMaskedAndHTTPieMethodIsQuotedOrRejected() throws {
        var request = draft
        request.auth = .apiKey
        request.apiKeyName = "Accept"
        for location in APIKeyLocation.allCases {
            request.apiKeyLocation = location
            let result = try LiveRequestRepresentation(
                request, environment: nil, representation: .http, revealValues: true)
            XCTAssertFalse(result.text.contains("private-token"))
        }
        request.method = HTTPMethod(rawValue: "PROPFIND")!
        let command = try CommandGenerator.generate(request, environment: nil, target: .httpie)
        XCTAssertTrue(command.contains("'PROPFIND'"))
        for method in ["-x", "custom.host", "GET$X", "GET'R"] {
            request.method = try XCTUnwrap(HTTPMethod(rawValue: method))
            XCTAssertThrowsError(
                try CommandGenerator.generate(request, environment: nil, target: .httpie))
            let curl = try CommandGenerator.generate(request, environment: nil, target: .curl)
            XCTAssertTrue(try CommandWords.parse(curl).contains(method))
        }
    }
}
