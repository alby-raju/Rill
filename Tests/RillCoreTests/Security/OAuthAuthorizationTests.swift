import XCTest

@testable import RillCore

@MainActor final class OAuthAuthorizationTests: XCTestCase {
    private actor Issuer {
        var serial = 0
        let expiry: Date?
        init(expiry: Date?) { self.expiry = expiry }
        func issue() -> OAuthToken {
            serial += 1
            return OAuthToken(accessToken: "grant-\(serial)", expiresAt: expiry, scope: nil)
        }
    }

    func testGrantsAreRenewedBeforeExpiryAndUnspecifiedLifetimesAreNeverReused() async throws {
        let start = Date(timeIntervalSince1970: 100)
        for (lifetime, margin) in [(100.0, 10.0), (3600, 30)] {
            let issuer = Issuer(expiry: start.addingTimeInterval(lifetime))
            let cache = OAuthGrantCache { await issuer.issue() }
            let first = try await cache.token { start }
            let reuse = try await cache.token { start.addingTimeInterval(lifetime - margin - 1) }
            let renewed = try await cache.token { start.addingTimeInterval(lifetime - margin) }
            XCTAssertEqual(first, "grant-1")
            XCTAssertEqual(first, reuse)
            XCTAssertEqual(renewed, "grant-2")
        }
        let unknown = Issuer(expiry: nil)
        let uncached = OAuthGrantCache { await unknown.issue() }
        let first = try await uncached.token()
        let second = try await uncached.token()
        XCTAssertNotEqual(first, second)
    }

    func testMalformedAndExpiredTokensNeverReachAPI() async throws {
        for value in ["expired", "=padding", "space in token", "token=mid", "nonASCIIé", ""] {
            let cache = OAuthGrantCache {
                OAuthToken(
                    accessToken: value, expiresAt: value == "expired" ? .distantPast : nil,
                    scope: nil)
            }
            do {
                _ = try await cache.token()
                XCTFail("Unusable token accepted")
            } catch { XCTAssertEqual(error as? OAuthError, .invalidResponse) }
        }
    }

    func testScopedPlanningChecksResolvedAPIOriginWithoutFetchingCredentials() throws {
        var config = OAuthConfiguration()
        config.clientID = "fixture"
        config.clientAuthentication = .basic
        config.tokenEndpoint = "https://identity.example.test/token"
        let grant = try OAuthAuthorization(
            configuration: config, origin: "https://API.example.test:443", secret: nil)
        var request = RequestDraft()
        request.url = "{{target}}/health"
        try OAuthAuthorization.$current.withValue(grant) {
            func check(_ target: String) throws -> Bool {
                try RequestEngine.prepareForPlanning(
                    request, environment: WorkflowEngine.environment(["target": target]))
            }
            XCTAssertTrue(try check("https://api.example.test"))
            XCTAssertThrowsError(try check("http://api.example.test"))
            XCTAssertThrowsError(try check("https://api.example.test:444"))
            XCTAssertThrowsError(try check("https://api.example.test.other"))
            for name in ["Host", "authorization"] {
                request.headers = [Field(name: name, value: "{{secret:deferred}}")]
                XCTAssertThrowsError(try check("https://api.example.test"))
            }
        }
        XCTAssertNil(OAuthAuthorization.current)
        config.tokenEndpoint = "http://127.0.0.1/token"
        XCTAssertThrowsError(
            try OAuthAuthorization(configuration: config, origin: "https://api.test", secret: nil))
    }
}
