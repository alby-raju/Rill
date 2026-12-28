import XCTest

@testable import RillCore

final class AgentRequestSummaryTests: XCTestCase {
    func testMethodAndResourceShapeDistinguishListLookupAndCreation() {
        var draft = RequestDraft()
        draft.url = "https://demo.test/v2/orders"
        let list = AgentRequestSummary(draft, environment: nil)
        XCTAssertTrue(list.purpose.contains("list of orders"))
        draft.method = .POST
        let create = AgentRequestSummary(draft, environment: nil)
        XCTAssertTrue(create.purpose.contains("create a new order"))
        draft.method = .GET
        draft.url += "/:id"
        let lookup = AgentRequestSummary(draft, environment: nil)
        XCTAssertTrue(lookup.purpose.contains("specific order"))
        XCTAssertEqual(lookup.endpoint, "GET https://demo.test/v2/orders/…")
    }

    func testOverviewIncludesMeaningAndUsefulConfigurationWithoutQuotingValues() {
        var draft = RequestDraft()
        draft.url = "https://demo.test/api/v1/admin/summary?filter=PRIVATE#PRIVATE"
        draft.auth = .bearer
        draft.credential = "PRIVATE"
        draft.body = #"{"scope":"PRIVATE"}"#
        draft.expectedStatus = "200"
        draft.bodyContains = "PRIVATE"
        var disabled = ResponseAssertion()
        disabled.enabled = false
        draft.assertions = [disabled]

        let overview = AgentRequestSummary(draft, environment: nil)
        XCTAssertEqual(overview.endpoint, "GET https://demo.test/api/v1/admin/summary")
        XCTAssertTrue(overview.purpose.contains("administrative"))
        XCTAssertTrue(overview.purpose.contains("likely"))
        for fact in ["Bearer", "JSON body", "HTTP 200", "1 response check", "body with GET"] {
            XCTAssertTrue(overview.configuration.contains(fact), fact)
        }
        XCTAssertFalse(overview.configuration.contains("PRIVATE"))

        draft.bodyMode = RequestBodyMode.none
        let inactive = AgentRequestSummary(draft, environment: nil)
        XCTAssertFalse(inactive.configuration.contains("body"))
    }

    func testLoginByNameAndExplicitOriginDoNotDiscloseUntrustedInput() {
        var draft = RequestDraft()
        draft.method = .POST
        draft.name = "Demo login API PRIVATE"
        draft.url = "https://original.test/accounts/:user/PRIVATE/{{secret:PRIVATE}}"
        draft.pathParameters = [Field(name: "user", value: "PRIVATE")]
        draft.headers = [Field(name: "Authorization", value: "PRIVATE")]
        let review = AgentRequestSummary(draft, environment: nil, origin: "https://stage.test:9443")
        XCTAssertEqual(review.endpoint, "POST https://stage.test:9443/accounts/…/…/…")
        XCTAssertTrue(review.purpose.contains("sign-in"))
        XCTAssertTrue(review.configuration.contains("Authorization header"))
        XCTAssertTrue(review.configuration.contains("HTTP 2xx"))
        XCTAssertFalse((review.purpose + review.configuration).contains("PRIVATE"))
    }

    func testMaskedVariablesAndUserInfoNeverAppearInTheEndpoint() {
        var draft = RequestDraft()
        draft.url = "{{baseUrl}}/users/98765/{{id}}/profile?name=PRIVATE"
        var environment = Environment(name: "Development")
        environment.variables = [
            Field(name: "baseUrl", value: "https://{{host}}/PRIVATE"),
            Field(name: "host", value: "demo.test"),
            Field(name: "id", value: "PRIVATE"),
        ]
        let safe = AgentRequestSummary(draft, environment: environment)
        XCTAssertEqual(safe.endpoint, "GET https://demo.test/…/users/…/…/profile")
        environment.variables[1].isMasked = true
        let masked = AgentRequestSummary(draft, environment: environment)
        XCTAssertFalse(masked.endpoint.contains("demo.test"))
        XCTAssertFalse(masked.endpoint.contains("PRIVATE"))
        draft.url = "https://person:PRIVATE@demo.test/health"
        XCTAssertFalse(AgentRequestSummary(draft, environment: nil).endpoint.contains("PRIVATE"))
        let invalid = AgentRequestSummary(draft, environment: nil, origin: draft.url)
        XCTAssertFalse(invalid.endpoint.contains("PRIVATE"))
    }
}
