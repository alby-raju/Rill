import XCTest

@testable import RillCore

@MainActor final class AgentApprovalTests: XCTestCase {
    func testPermitHasExactlyOneWinner() async {
        let permit = AgentExecutionPermit()
        let winners = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<64 { group.addTask { permit.claim() } }
            var successes = 0
            for await won in group where won { successes += 1 }
            return successes
        }
        XCTAssertEqual(winners, 1)
        XCTAssertFalse(permit.claim())
    }

    func testOriginMethodAttemptAndIdentityAreRechecked() throws {
        let id = UUID()
        let review = try ReviewedTraffic(
            steps: [(id, "GET", "https://example.org:443")], limit: 1, load: false)
        let target = URLRequest(url: try XCTUnwrap(URL(string: "https://example.org/customers")))
        XCTAssertThrowsError(try review.authorize(target, id: UUID()))
        for destination in [
            "https://other.example.org", "https://example.org:8443", "http://example.org",
        ] {
            let changed = URLRequest(url: try XCTUnwrap(URL(string: destination)))
            XCTAssertThrowsError(try review.authorize(changed, id: id))
        }
        var changed = target
        changed.httpMethod = "PUT"
        XCTAssertThrowsError(try review.authorize(changed, id: id))
        for header in ["Host", "X-HTTP-Method-Override", "X-Method-Override", "X-HTTP-Method"] {
            changed = target
            changed.setValue("override", forHTTPHeaderField: header)
            XCTAssertThrowsError(try review.authorize(changed, id: id))
        }
        try review.authorize(target, id: id)
        XCTAssertThrowsError(try review.authorize(target, id: id))
    }

    func testUnsupportedDestinationsAndLoadsCannotBeReviewed() throws {
        let id = UUID()
        func plan(_ origin: String, method: String = "GET", attempts: Int = 1) throws
            -> ReviewedTraffic
        {
            try ReviewedTraffic(steps: [(id, method, origin)], limit: attempts, load: true)
        }
        for origin in [
            "deferred", "http://example.org", "https://user@example.org",
            "https://example.org/path",
        ] {
            XCTAssertThrowsError(try plan(origin))
        }
        XCTAssertThrowsError(try plan("https://example.org", method: "POST"))
        XCTAssertThrowsError(
            try plan(
                "https://example.org", attempts: AgentCapabilityCatalog.reviewedCount.upperBound + 1
            ))
        XCTAssertNoThrow(try plan("http://127.0.0.1:9090", method: "HEAD"))
    }
}
