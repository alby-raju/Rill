import XCTest

@testable import RillCore

final class ProjectAuditTests: XCTestCase {
    func testProjectSourceCoordinatesAndSemanticComparison() throws {
        let before = """
            {"info":{"schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
              "item":[{"name":"folder","item":[
                {"name":"private","request":{"method":"GET","url":"private","data":0.5}}
              ]}]}
            """
        let input = Data(before.utf8)
        let report = try ProjectAudit.inspect(input)
        XCTAssertEqual(report.requests, 1)
        XCTAssertEqual(report.findings.last?.after?.line, 3)
        XCTAssertEqual(report.findings.last?.after?.byteColumn, 5)
        XCTAssertEqual(report.findings.last?.after?.pointer, "/item/0/item/0")
        let equivalent = before.replacingOccurrences(of: "0.5", with: "5e-1").replacingOccurrences(
            of: "\n", with: "\r\n")
        XCTAssertFalse(try ProjectAudit.inspect(input, comparing: Data(equivalent.utf8)).changed)
        let after = Data(equivalent.replacingOccurrences(of: "GET", with: "PUT").utf8)
        let changes = try ProjectAudit.inspect(input, comparing: after)
        XCTAssertEqual(changes.findings.map(\.fields), [["method"]])
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(changes), as: UTF8.self).contains("private"))
        XCTAssertThrowsError(try ProjectAudit.inspect(Data("{\n \"item\":@}".utf8))) { error in
            XCTAssertEqual((error as? ProjectAudit.Invalid)?.line, 2)
            XCTAssertEqual((error as? ProjectAudit.Invalid)?.byteColumn, 9)
        }
    }
    func testNativeReorderUsesRequestIdentityAndRedactsValues() throws {
        var workspace = Workspace()
        workspace.requests = [RequestDraft(), RequestDraft()]
        let input = try WorkspaceFile.encode(workspace)
        workspace.requests.reverse()
        workspace.requests[0].body = "sentinel"
        let result = try ProjectAudit.inspect(input, comparing: WorkspaceFile.encode(workspace))
        XCTAssertEqual(result.findings.map(\.fields), [["body", "position"], ["position"]])
        XCTAssertThrowsError(try ProjectAudit.inspect(Data(#"{"requests":[],"requests":[]}"#.utf8)))
    }

    func testHTTPieWorkspacePositionsVariablesAndUTF8Columns() throws {
        let input = """
            {"meta":{"format":"httpie","contentType":"workspace","version":"1.0.0"},
            "entry":{"name":"PRIVATE_☕","collections":[{"requests":[{"method":"GET","url":"PRIVATE_URL"}]}],
            "drafts":[{"method":"POST","url":"PRIVATE_DRAFT","body":{"type":"none"}}],
            "environments":[{"name":"PRIVATE_ENV","variables":[{"name":"PRIVATE_KEY","value":"PRIVATE_A"}]}]}}
            """
        let data = Data(input.utf8)
        let report = try ProjectAudit.inspect(data)
        XCTAssertEqual(report.requests, 2)
        XCTAssertEqual(
            report.findings.map { $0.after!.pointer },
            [
                "", "/entry", "/entry/collections/0", "/entry/collections/0/requests/0",
                "/entry/drafts/0", "/entry/environments/0", "/entry/environments/0/variables/0",
            ])
        let line = input.split(separator: "\n")[1]
        let column = try XCTUnwrap(line.range(of: #"{"method""#)).lowerBound
        XCTAssertEqual(report.findings[3].after?.byteColumn, line[..<column].utf8.count + 1)
        let edited = input.replacingOccurrences(of: "PRIVATE_A", with: "PRIVATE_B")
            .replacingOccurrences(of: "PRIVATE_DRAFT", with: "PRIVATE_OTHER")
        let result = try ProjectAudit.inspect(data, comparing: Data(edited.utf8))
        XCTAssertEqual(result.findings.map(\.fields), [["url"], ["value"]])
        XCTAssertEqual(result.findings.last?.before?.line, 4)
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("PRIVATE_"))
    }

    func testHARSeparatesCapturedMetadataFromWrappedRequest() throws {
        let source = """
            {"log":{"version":"1.2","entries":[
              {"request":{"method":"GET","url":"PRIVATE_URL"},"response":{"status":200},"PRIVATE_KEY":"A"}
            ]}}
            """
        let candidate = source.replacingOccurrences(of: "GET", with: "POST")
            .replacingOccurrences(of: "200", with: "201")
            .replacingOccurrences(of: #""A""#, with: #""B""#)
        let result = try ProjectAudit.inspect(Data(source.utf8), comparing: Data(candidate.utf8))
        XCTAssertEqual(result.findings.map(\.fields), [["method", "other", "response"]])
        XCTAssertEqual(result.findings.first?.after?.pointer, "/log/entries/0")
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("PRIVATE_"))
    }

    func testInsomniaReorderUsesResourceIDWithoutPrintingIt() throws {
        let group = #"{"_id":"PRIVATE_space","_type":"workspace"}"#
        let one = #"{"_id":"PRIVATE_a","_type":"request","method":"GET","url":"PRIVATE_URL"}"#
        let two = #"{"_id":"PRIVATE_b","_type":"environment","data":{"PRIVATE_KEY":0.25}}"#
        func document(_ rows: [String]) -> Data {
            Data("{\"__export_format\":4,\"resources\":[\(rows.joined(separator: ","))]}".utf8)
        }
        let source = document([group, one, two])
        let result = try ProjectAudit.inspect(
            source,
            comparing: document([
                group, two.replacingOccurrences(of: "0.25", with: "25e-2"),
                one.replacingOccurrences(of: "GET", with: "PUT"),
            ]))
        XCTAssertEqual(result.findings.map(\.fields), [["position"], ["method", "position"]])
        XCTAssertEqual(result.findings.last?.before?.pointer, "/resources/1")
        XCTAssertEqual(result.findings.last?.after?.pointer, "/resources/2")
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("PRIVATE_"))
        XCTAssertThrowsError(try ProjectAudit.inspect(document([group, one, one])))
        XCTAssertThrowsError(try ProjectAudit.inspect(document([one])))
    }

    func testPostmanScopesRejectMixedFormatsAndLocateInvalidRows() throws {
        let input =
            #"{"_postman_variable_scope":"environment","values":[{"key":"PRIVATE_X","enabled":false}]}"#
        let environment = Data([0xef, 0xbb, 0xbf]) + Data(input.utf8)
        let globals = Data(input.replacingOccurrences(of: "environment", with: "globals").utf8)
        XCTAssertEqual(try ProjectAudit.inspect(globals).format, "postman.globals")
        let before = try ProjectAudit.inspect(environment)
        XCTAssertEqual(before.findings.first?.after?.byteColumn, 4)
        XCTAssertEqual(before.findings.last?.after?.pointer, "/values/0")
        XCTAssertThrowsError(try ProjectAudit.inspect(environment, comparing: globals))
        let bad = Data("{\"_postman_variable_scope\":\"environment\",\"values\":[\r\n  null]}".utf8)
        XCTAssertThrowsError(try ProjectAudit.inspect(environment, comparing: bad)) { error in
            XCTAssertEqual((error as? ProjectAudit.Invalid)?.file, 2)
            XCTAssertEqual((error as? ProjectAudit.Invalid)?.line, 2)
            XCTAssertEqual((error as? ProjectAudit.Invalid)?.byteColumn, 3)
        }
        for text in [
            #"{"version":1,"requests":[],"log":{"version":"1.2","entries":[]}}"#,
            #"{"log":{"version":"1.2","entries":[]}}"#,
            #"{"meta":{"format":"httpie","contentType":"request","version":"2"},"entry":{}}"#,
            #"{"meta":{"format":"httpie","contentType":"PRIVATE","version":"1.0.0"},"entry":{}}"#,
            #"{"info":{"schema":"https://fake-schema.getpostman.com/json/collection/v2.1.0/collection.json"},"item":[]}"#,
        ] {
            XCTAssertThrowsError(try ProjectAudit.inspect(Data(text.utf8)))
        }
    }

}
