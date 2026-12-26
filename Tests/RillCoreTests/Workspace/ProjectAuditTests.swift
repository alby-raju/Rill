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
}
