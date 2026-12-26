import XCTest

@testable import RillCore

final class PayloadExchangeTests: XCTestCase {
    func testExplicitEmptyIsDistinctFromOmittedAcrossEveryDesktopFormat() throws {
        for method: HTTPMethod in [.GET, .HEAD, .POST] {
            for payload: String? in [nil, "", " ", "body ☕"] {
                var workspace = Workspace.starter
                var request = workspace.requests[0]
                request.url = "https://example.test/resource"
                request.method = method
                request.bodyMode = payload == nil ? RequestBodyMode.none : .text
                request.contentType = "text/plain"
                request.body = payload ?? ""
                workspace.requests = [request]
                func check(_ result: RequestDraft?, _ format: String) throws {
                    let copy = try XCTUnwrap(result, format)
                    XCTAssertEqual(copy.method, method, format)
                    XCTAssertEqual(copy.bodyMode, request.bodyMode, format)
                    XCTAssertEqual(copy.body, request.body, format)
                    XCTAssertEqual(
                        try RequestEngine.prepare(copy, environment: nil).httpBody,
                        payload.map { Data($0.utf8) }, format)
                }
                let exchange = HTTPieDesktopDocument(workspace: workspace)
                let desktop = try exchange.encoded([request.id.uuidString])
                try check(
                    HTTPieDesktopImporter.parse(desktop).workspace.requests.first, "HTTPie Desktop")
                try check(
                    PostmanImporter.parse(PostmanExporter.collection(workspace)).workspace.requests
                        .first, "Postman")
                let insomnia = try InsomniaExporter.collection(workspace, environment: nil)
                try check(InsomniaImporter.parse(insomnia).workspace.requests.first, "Insomnia")
                let bruno = try BrunoExporter.request(request)
                try check(
                    BrunoImporter.parse(
                        [ImportFile(path: "request.bru", data: bruno)], standalone: true
                    ).workspace.requests.first, "Bruno")
                try check(
                    HARImporter.parse(HARExporter.request(request, environment: nil)).first?
                        .request, "HAR")
                for target in CommandTarget.allCases {
                    let command = try CommandGenerator.generate(
                        request, environment: nil, target: target)
                    try check(CommandImporter.parse(command).request, target.rawValue)
                }
            }
        }
    }
}
