import XCTest

@testable import RillCore

final class CommandFileInputTests: XCTestCase {
    func testDirectURLShortcutsKeepExplicitSchemesAndTemplates() throws {
        XCTAssertEqual(
            try CommandImporter.desktopAddress("example.test/a/:id", defaultScheme: "https"),
            "https://example.test/a/:id")
        XCTAssertEqual(
            try CommandImporter.desktopAddress(":9080/path", defaultScheme: "http"),
            "http://localhost:9080/path")
        XCTAssertEqual(
            try CommandImporter.desktopAddress("https://one.test/", defaultScheme: "http"),
            "https://one.test/")
        XCTAssertEqual(
            try CommandImporter.desktopAddress("{{base}}/path", defaultScheme: "http"),
            "{{base}}/path")
        for source in [":0/path", "user:secret@host/path", "/path", ":65536", "not a host"] {
            XCTAssertThrowsError(try CommandImporter.desktopAddress(source, defaultScheme: "https"))
        }
    }
    private func selected(_ command: String, contents: [String]) throws -> CommandImport {
        var files = [CommandFileInput: Data]()
        for value in contents {
            do {
                _ = try CommandImporter.parse(command, selectedFiles: files)
                XCTFail("Unreviewed file was accepted")
            } catch let input as CommandFileInput {
                XCTAssertFalse(input.filename.contains("/"))
                XCTAssertThrowsError(
                    try CommandImporter.parse(
                        command,
                        selectedFiles: files.merging(
                            [input: Data([0xff])],
                            uniquingKeysWith: { _, replacement in replacement })))
                files[input] = Data(value.utf8)
            }
        }
        return try CommandImporter.parse(command, selectedFiles: files)
    }
    func testFileItemsRequireLocalReselectionAndKeepLiterals() throws {
        let command =
            #"https --path-as-is :8080/a/../b 'x\=id==@/never/read' 'tag==next' 'X-ID:@/never/read' 'items[1][id]:=@/never/read' 'message=@/never/read'"#
        let result = try selected(
            command, contents: ["a + b", "abc\n", "9007199254740993", "{{secret:never}}"])
        XCTAssertEqual(result.request.url, "https://localhost:8080/a/../b")
        XCTAssertEqual(result.request.parameters.map(\.name), ["x=id", "tag"])
        let request = try RequestEngine.prepare(result.request, environment: nil)
        XCTAssertEqual(
            request.url?.absoluteString, "https://localhost:8080/a/../b?x%3Did=a%20%2B%20b&tag=next"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-ID"), "abc")
        let bytes = try XCTUnwrap(request.httpBody)
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("9007199254740993"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(object["message"] as? String, "{{secret:never}}")
        XCTAssertEqual((object["items"] as? [Any])?.count, 2)
        let form = try selected(
            "http --form :/endpoint 'tag=@file' tag=two", contents: ["{{secret:never}}"])
        XCTAssertEqual(form.request.url, "http://localhost/endpoint")
        XCTAssertEqual(
            try RequestEngine.prepare(form.request, environment: nil).httpBody,
            Data("tag=%7B%7Bsecret%3Anever%7D%7D&tag=two".utf8))
        XCTAssertThrowsError(
            try selected("http :/ 'X-Value:@file'", contents: ["x\nUntrusted: header"]))
        XCTAssertThrowsError(try selected("http :/ 'value:=@file'", contents: ["not-json"]))
    }
    func testEscapedDelimitersArraysAndUploadMetadata() throws {
        let result = try CommandImporter.parse(
            #"http --default-scheme=https example.test '[0][a\=b]=ok' '[1][x\:y]:=true' '[2][a\@b]=text'"#
        )
        XCTAssertEqual(result.request.url, "https://example.test")
        XCTAssertEqual(result.request.body, #"[{"a=b":"ok"},{"x:y":true},{"a@b":"text"}]"#)
        XCTAssertThrowsError(try CommandImporter.parse("http :65536/"))
        XCTAssertThrowsError(try CommandImporter.parse("http --default-scheme=file example.test"))
        let binary = try CommandImporter.parse(
            "http HEAD example.test '@/never/read;type=image/png'")
        XCTAssertEqual(binary.request.binaryFile?.fileID, 0)
        XCTAssertEqual(binary.request.binaryContentType, "image/png")
        let upload = try CommandImporter.parse(
            "http --multipart example.test first=one 'second@/never/read;filename=shown.txt' third=two"
        )
        XCTAssertEqual(upload.request.multipartParts?.map(\.name), ["first", "second", "third"])
        XCTAssertEqual(upload.request.multipartParts?[1].filename, "shown.txt")
        XCTAssertEqual(upload.request.multipartParts?[1].file?.fileID, 0)
    }
    func testCurlFileReviewAndCredentialRedaction() throws {
        let result = try selected(
            "curl --proto-default https example.test -H @headers --data @text --data-urlencode key@value",
            contents: [
                "Authorization: Bearer PRIVATE_VALUE\r\nX-Test: safe\r\n", "line\nnext", "a+b",
            ])
        XCTAssertEqual(result.request.url, "https://example.test")
        XCTAssertEqual(result.request.auth, .bearer)
        XCTAssertFalse(result.reviewText.contains("PRIVATE_VALUE"))
        XCTAssertEqual(result.request.body, "linenext&key=a%2Bb")
        XCTAssertEqual(result.request.headers.map(\.name), ["X-Test"])
    }
}
