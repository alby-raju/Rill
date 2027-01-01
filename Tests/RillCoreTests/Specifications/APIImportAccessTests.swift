import XCTest

@testable import RillCore

@MainActor final class APIImportAccessTests: XCTestCase {
    private func definition() throws -> APIDefinition {
        let text = """
            openapi: 3.0.3
            info: {title: Orders}
            servers: [{url: 'https://orders.test/api'}]
            components:
              securitySchemes:
                staff: {type: http, scheme: bearer}
                partner: {type: http, scheme: bearer}
                basic: {type: http, scheme: basic}
                tenant: {type: apiKey, in: header, name: X-Tenant}
            security: [{staff: []}]
            paths:
              /a:
                get: {tags: [Read], responses: {'200': {}}}
              /b:
                get: {tags: [Read], responses: {'200': {}}}
              /c:
                get: {tags: [Admin], responses: {'200': {}}}
              /public:
                get: {security: [], responses: {'200': {}}}
              /optional:
                get: {security: [{staff: []}, {}], responses: {'200': {}}}
              /other:
                get: {servers: [{url: 'https://other.test'}], responses: {'200': {}}}
              /otherport:
                get: {servers: [{url: 'https://orders.test:9443'}], responses: {'200': {}}}
              /plain:
                get: {servers: [{url: 'http://orders.test'}], responses: {'200': {}}}
              /partner:
                get: {security: [{partner: []}], responses: {'200': {}}}
              /both:
                get: {security: [{staff: [], tenant: []}], responses: {'200': {}}}
              /either:
                get: {security: [{basic: []}, {tenant: []}], responses: {'200': {}}}
            """
        return try APIDefinitionLoader.parse(Data(text.utf8), location: "orders.yaml")
    }

    private func input(_ value: String) -> APIAccessInput {
        var input = APIAccessInput()
        input.value = value
        return input
    }

    func testSignOutClearsCachedCredentialsAndRejectsLatePrompts() async throws {
        let session = APISignInSession()
        let origin = "https://orders.test"
        let method = APISignIn(name: "staff", kind: .bearer)
        let initial = input("synthetic-first")
        _ = try await session.resolver(origin: origin, methods: [method]) { _ in initial }
        let cached = try await session.resolver(origin: origin, methods: [method]) { _ in
            throw APIAccessError.incomplete
        }
        XCTAssertEqual(try cached.resolve("access_0"), initial.value)
        await session.forget()
        do {
            _ = try await session.resolver(origin: origin, methods: [method]) { _ in
                await session.forget()
                return initial
            }
            XCTFail("Sign-out left a cached credential or accepted a late sign-in")
        } catch is CancellationError {}
        let replacement = input("synthetic-second")
        let fresh = try await session.resolver(origin: origin, methods: [method]) { _ in replacement
        }
        XCTAssertEqual(try fresh.resolve("access_0"), replacement.value)
    }

    private func file() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("workspace.json")
    }

    func testOneCredentialOnlyForMatchingOperationsAndLocalEditsSurviveRefresh() async throws {
        let url = file()
        let vault = TestCredentials()
        let session = WorkspaceSession(
            url: url, credentials: TestCredentials(), namedCredentials: vault)
        let empty = try await session.open(emptyIfMissing: true)
        let spec = try definition()
        var access = APIImportAccess(spec)
        let index = try XCTUnwrap(access.groups.firstIndex { $0.requests.contains("GET /a") })
        XCTAssertEqual(Set(access.groups[index].requests), ["GET /a", "GET /b", "GET /c"])
        access.groups[index].inputs[0] = input("Bearer private-value")
        let plan = try APIImportPlan(spec, current: empty, access: access)
        XCTAssertEqual(vault.count, 0)
        XCTAssertFalse(plan.accessSummary.joined().contains("private-value"))
        _ = try await session.applyAPIPlan(plan, current: empty)
        XCTAssertEqual(vault.nonemptyCount, 1)
        let stored = try await session.open()
        let targets = stored.requests.filter { $0.authProfileID != nil }
        XCTAssertEqual(targets.count, 3)
        XCTAssertEqual(Set(targets.compactMap(\.authProfileID)).count, 1)
        XCTAssertTrue(stored.requests.allSatisfy { $0.credential.isEmpty })
        XCTAssertTrue(stored.collections.allSatisfy { $0.authProfileID == nil })
        XCTAssertEqual(stored.authProfiles?.count, 1)
        XCTAssertFalse(
            String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("private-value"))
        for target in targets {
            let baseline = try XCTUnwrap(target.apiLink?.baseline)
            XCTAssertFalse(String(decoding: baseline, as: UTF8.self).contains("private-value"))
            let request = try RequestEngine.prepare(
                target, environment: nil, profiles: stored.authProfiles ?? [],
                secrets: NamedSecretResolver(catalog: stored.namedSecrets ?? [], credentials: vault)
            )
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Authorization"), "Bearer private-value")
        }
        let refresh = try APIImportPlan(spec, current: stored, refreshing: spec.source.id)
        XCTAssertEqual(refresh.changes.filter { $0.state == .locallyEdited }.count, 3)
        XCTAssertThrowsError(
            try APIImportPlan(spec, current: stored, refreshing: spec.source.id, access: access))
    }

    func testCollectionEnvironmentAndDestinationEnforcedBeforeSecretLookup() throws {
        let staging = Environment(name: "Staging")
        let prod = Environment(name: "Production")
        var current = Workspace()
        current.environments = [staging, prod]
        let api = try definition()
        var access = APIImportAccess(api, environmentID: staging.id)
        access.selectedCollections = ["Read"]
        let index = try XCTUnwrap(access.groups.firstIndex { $0.requests.contains("GET /a") })
        access.groups[index].inputs[0] = input("abc")
        let plan = try APIImportPlan(api, current: current, access: access)
        let stored = try plan.applying(to: current)
        XCTAssertEqual(stored.requests.filter { $0.authProfileID != nil }.count, 2)
        let draft = try XCTUnwrap(stored.requests.first { $0.authProfileID != nil })
        func blocked(_ request: RequestDraft, environment: Environment?, reason: APIAccessError) {
            XCTAssertThrowsError(
                try RequestEngine.prepare(
                    request, environment: environment, profiles: stored.authProfiles ?? []
                ) { _ in
                    XCTFail("Do not consult a secret outside the reviewed scope")
                    return ""
                }
            ) { XCTAssertEqual($0 as? APIAccessError, reason) }
        }
        blocked(draft, environment: prod, reason: .environment)
        blocked(draft, environment: nil, reason: .environment)
        var moved = draft
        moved.collectionID = UUID()
        blocked(moved, environment: staging, reason: .collection)
        moved.clearImportedAccess()
        XCTAssertNil(moved.importedAccess)
        XCTAssertNil(moved.authProfileID)
        for url in ["https://other.test/a", "https://orders.test:9443/a", "http://orders.test/a"] {
            var edited = draft
            edited.url = url
            blocked(edited, environment: staging, reason: .server)
        }
        let override = try RunServer("https://other.test")
        RunServer.$current.withValue(override) {
            blocked(draft, environment: staging, reason: .server)
        }
        _ = try RequestEngine.preview(
            draft, environment: staging, profiles: stored.authProfiles ?? [])
        let client = try FrozenClientRequest.capture(
            draft, environment: staging, profiles: stored.authProfiles ?? [])
        XCTAssertEqual(
            client.headers.first { $0.key.lowercased() == "authorization" }?.value, "[REDACTED]")
        XCTAssertThrowsError(
            try FrozenClientRequest.capture(
                draft, environment: prod, profiles: stored.authProfiles ?? []))
    }

    func testSeveralCollectionsAndEnvironmentsKeepTrustAndSignInScopedAfterMerge() throws {
        let api = try definition()
        var workspace = Workspace()
        let environments = ["Dev", "QA", "Production"].map { Environment(name: $0) }
        workspace.environments = environments
        var access = APIImportAccess(api)
        access.selectedCollections = ["Read", "Admin"]
        access.selectedEnvironments = Set(environments.prefix(2).map(\.id))
        let index = try XCTUnwrap(access.groups.firstIndex { $0.requests.contains("GET /a") })
        access.groups[index].inputs[0] = input("secret")
        var tls = TLSProfile()
        tls.mode = .system
        tls.name = "Internal"
        workspace.tlsProfiles = [tls]
        access.trust["https://orders.test", default: .init()].savedID = tls.id
        let saved = try APIImportPlan(api, current: workspace, access: access).applying(
            to: workspace)
        let merged = try WorkspaceImport.merging(saved, into: Workspace())
        XCTAssertEqual(merged.requests.filter { $0.tlsProfileID != nil }.count, 3)
        let draft = try XCTUnwrap(merged.requests.first { $0.authProfileID != nil })
        XCTAssertNotEqual(draft.tlsProfileID, tls.id)
        for environment in merged.environments {
            if environment.name == "Production" {
                XCTAssertThrowsError(
                    try RequestEngine.preview(
                        draft, environment: environment, profiles: merged.authProfiles ?? []))
            } else {
                _ = try RequestEngine.preview(
                    draft, environment: environment, profiles: merged.authProfiles ?? [])
            }
        }
        var cleared = draft
        cleared.clearImportedAccess()
        XCTAssertNil(cleared.tlsProfileID)
        XCTAssertNil(cleared.authProfileID)
    }

    func testBasicImportAndExplicitReuseOfSavedSignIn() async throws {
        let api = try definition()
        let vault = TestCredentials()
        let session = WorkspaceSession(
            url: file(), credentials: TestCredentials(), namedCredentials: vault)
        let empty = try await session.open(emptyIfMissing: true)
        var access = APIImportAccess(api)
        let index = try XCTUnwrap(access.groups.firstIndex { $0.requests.contains("GET /either") })
        var credentials = input("private:password")
        access.groups[index].inputs[0] = credentials
        XCTAssertThrowsError(try APIImportPlan(api, current: empty, access: access))
        credentials.username = "tester"
        access.groups[index].inputs[0] = credentials
        let plan = try APIImportPlan(api, current: empty, access: access)
        let saved = try await session.applyAPIPlan(plan, current: empty)
        XCTAssertFalse(
            String(decoding: try WorkspaceFile.encode(saved), as: UTF8.self).contains(
                "private:password"))
        let profile = try XCTUnwrap(saved.authProfiles?.first)
        let single = try api.exampleImport(for: "GET /either")
        var reuse = APIImportAccess(single)
        let group = try XCTUnwrap(reuse.groups.indices.first)
        reuse.groups[group].inputs[0, default: .init()].savedID = profile.id
        let second = try APIImportPlan(single, current: saved, access: reuse)
        let result = try await session.applyAPIPlan(second, current: saved)
        XCTAssertEqual(vault.count, 1)
        XCTAssertEqual(result.requests.filter { $0.authProfileID == profile.id }.count, 2)
        let request = try XCTUnwrap(result.requests.last)
        let prepared = try RequestEngine.prepare(
            request, environment: nil, profiles: result.authProfiles ?? [],
            secrets: NamedSecretResolver(catalog: result.namedSecrets ?? [], credentials: vault))
        XCTAssertEqual(
            prepared.value(forHTTPHeaderField: "Authorization"),
            "Basic " + Data("tester:private:password".utf8).base64EncodedString())
    }

    func testAlternativeAndCombinedSchemesRequireCorrectInputs() async throws {
        let api = try definition()
        let vault = TestCredentials()
        let session = WorkspaceSession(
            url: file(), credentials: TestCredentials(), namedCredentials: vault)
        let empty = try await session.open(emptyIfMissing: true)
        var access = APIImportAccess(api)
        let either = try XCTUnwrap(access.groups.firstIndex { $0.requests.contains("GET /either") })
        let both = try XCTUnwrap(access.groups.firstIndex { $0.requests.contains("GET /both") })
        access.groups[either].inputs[0] = input("discarded")
        access.groups[either].option = 1
        XCTAssertTrue(access.groups[either].inputs.isEmpty)
        access.groups[either].inputs[0] = input("only-key")
        access.groups[both].inputs[0] = input("test-token")
        XCTAssertThrowsError(try APIImportPlan(api, current: empty, access: access))
        XCTAssertEqual(vault.count, 0)
        access.groups[both].inputs[1] = input("and-key")
        let plan = try APIImportPlan(api, current: empty, access: access)
        let result = try await session.applyAPIPlan(plan, current: empty)
        XCTAssertEqual(vault.nonemptyCount, 3)
        for key in ["GET /either", "GET /both"] {
            let draft = try XCTUnwrap(result.requests.first { $0.apiLink?.operationKey == key })
            let prepared = try RequestEngine.prepare(
                draft, environment: nil, profiles: result.authProfiles ?? [],
                secrets: NamedSecretResolver(catalog: result.namedSecrets ?? [], credentials: vault)
            )
            let masked = try CommandGenerator.generate(
                draft, environment: nil, target: .curl, profiles: result.authProfiles ?? [])
            XCTAssertTrue(masked.contains("REDACTED"))
            var changed = draft
            let replacement = UUID()
            changed.authProfileID = replacement
            changed.credential = "manually changed"
            changed.clearImportedAccess()
            XCTAssertEqual(changed.authProfileID, replacement)
            XCTAssertEqual(changed.credential, "manually changed")
            XCTAssertFalse(changed.headers.contains { $0.name == "X-Tenant" })
            XCTAssertEqual(
                prepared.value(forHTTPHeaderField: "X-Tenant"),
                key == "GET /both" ? "and-key" : "only-key")
            XCTAssertEqual(
                prepared.value(forHTTPHeaderField: "Authorization"),
                key == "GET /both" ? "Bearer test-token" : nil)
        }
    }

    func testMissingServerAndUndeclaredSecurityStayOptIn() async throws {
        let text = """
            swagger: '2.0'
            info: {title: Purchases}
            basePath: /v2
            paths:
              /one:
                get: {responses: {'200': {}}}
              /two:
                get: {responses: {'200': {}}}
              /public:
                get: {security: [], responses: {'200': {}}}
            """
        let api = try APIDefinitionLoader.parse(Data(text.utf8), location: "orders.yaml")
        XCTAssertTrue(APIImportAccess(api).origins.isEmpty)
        let ready = try api.preparedImport(
            edits: [:], selected: nil, missingServer: "https://test.example:8443")
        var edit = APIRequestSetup(try XCTUnwrap(api.operations.first))
        edit.server = "https://test.example:8443"
        let edited = try api.preparedImport(edits: [edit.key: edit], selected: "GET /two")
        XCTAssertEqual(
            ready.operations.map { $0.request.url }, edited.operations.map { $0.request.url })
        XCTAssertTrue(
            ready.operations.allSatisfy {
                $0.request.url.hasPrefix("https://test.example:8443/v2/")
            })
        var access = APIImportAccess(ready)
        let idx = try XCTUnwrap(access.groups.indices.first)
        XCTAssertNil(access.groups[idx].option)
        XCTAssertEqual(Set(access.groups[idx].requests), ["GET /one", "GET /two"])
        let store = TestCredentials()
        let session = WorkspaceSession(
            url: file(), credentials: TestCredentials(), namedCredentials: store)
        let empty = try await session.open(emptyIfMissing: true)
        XCTAssertTrue(
            try APIImportPlan(ready, current: empty, access: access).stagedSecrets.isEmpty)
        access.groups[idx].option = try XCTUnwrap(
            access.groups[idx].options.firstIndex { $0.first?.kind == .apiKey })
        var key = input("private-query-value")
        key.customKey = "ticket"
        key.customLocation = .query
        access.groups[idx].inputs[0] = key
        let plan = try APIImportPlan(ready, current: empty, access: access)
        let saved = try await session.applyAPIPlan(plan, current: empty)
        let draft = try XCTUnwrap(saved.requests.first { $0.authProfileID != nil })
        let profiles = saved.authProfiles ?? []
        let secrets = NamedSecretResolver(catalog: saved.namedSecrets ?? [], credentials: store)
        let command = try CommandGenerator.generate(
            draft, environment: nil, target: .curl, profiles: profiles, secrets: secrets)
        XCTAssertFalse(command.contains("private-query-value"))
        let actual = try RequestEngine.prepare(
            draft, environment: nil, profiles: profiles, secrets: secrets)
        XCTAssertEqual(actual.url?.query, "ticket=private-query-value")
    }

    func testRollsBackFirstSecretIfSecondWriteFails() async throws {
        struct RejectSecond: CredentialStore {
            let backing = TestCredentials()
            func read(_ id: UUID) throws -> String { try backing.read(id) }
            func write(_ value: String, id: UUID) throws {
                if !value.isEmpty && backing.nonemptyCount == 1 { throw WorkspaceError.unavailable }
                try backing.write(value, id: id)
            }
        }
        let url = file()
        let vault = RejectSecond()
        let session = WorkspaceSession(
            url: url, credentials: TestCredentials(), namedCredentials: vault)
        let empty = try await session.open(emptyIfMissing: true)
        let api = try definition()
        var access = APIImportAccess(api)
        let index = try XCTUnwrap(access.groups.firstIndex { $0.requests.contains("GET /both") })
        access.groups[index].inputs = [0: input("token"), 1: input("key")]
        let plan = try APIImportPlan(api, current: empty, access: access)
        do {
            _ = try await session.applyAPIPlan(plan, current: empty)
            XCTFail("Second write must fail")
        } catch { XCTAssertEqual(error as? WorkspaceError, .unavailable) }
        XCTAssertEqual(vault.backing.count, 2)
        XCTAssertEqual(vault.backing.nonemptyCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testStaleWorkspaceAndKeychainFailureLeaveNoCredentials() async throws {
        let url = file()
        let vault = TestCredentials()
        let session = WorkspaceSession(
            url: url, credentials: TestCredentials(), namedCredentials: vault)
        let empty = try await session.open(emptyIfMissing: true)
        let api = try definition()
        var access = APIImportAccess(api)
        let index = try XCTUnwrap(access.groups.indices.first)
        access.groups[index].inputs[0] = input("token")
        let plan = try APIImportPlan(api, current: empty, access: access)
        vault.failures(write: true)
        do {
            _ = try await session.applyAPIPlan(plan, current: empty)
            XCTFail("Keychain write should fail")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        vault.failures()
        let concurrent = WorkspaceSession(
            url: url, credentials: TestCredentials(), namedCredentials: vault)
        _ = try await concurrent.open(emptyIfMissing: true)
        try await concurrent.save(empty)
        do {
            _ = try await session.applyAPIPlan(plan, current: empty)
            XCTFail("Stale commit")
        } catch { XCTAssertEqual(error as? WorkspaceError, .conflict) }
        XCTAssertEqual(vault.count, 0)
    }

    func testPrivateDownloadAndScopedRunAfterReopen() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["RILL_TEST_TLS_URL"], let dir = env["RILL_TEST_TLS_DIR"] else {
            throw XCTSkip("TLS fixture required")
        }
        let ca = try TLSProfiles.certificateData(
            Data(contentsOf: URL(fileURLWithPath: dir + "/ca.pem")))
        var tls = TLSProfile()
        tls.mode = .custom
        tls.anchors = [ca]
        var login = APIDocumentSignIn()
        login.kind = .bearer
        login.input = input("fixture-download-only")
        let spec = try await APISpecLocation(base + "/private/spec").fetch(tls: tls, signIn: login)
        let one = try spec.exampleImport(for: "GET /oauth/protected")
        let vault = TestCredentials()
        let session = WorkspaceSession(
            url: file(), credentials: TestCredentials(), namedCredentials: vault)
        var workspace = try await session.open(emptyIfMissing: true)
        let staging = Environment(name: "Staging")
        workspace.environments = [staging]
        workspace.selectedEnvironmentID = staging.id
        try await session.save(workspace)
        var access = APIImportAccess(one, environmentID: staging.id)
        let origin = try XCTUnwrap(access.origins.first)
        access.trust[origin, default: .init()].certificate = ca
        let index = try XCTUnwrap(access.groups.indices.first)
        access.groups[index].inputs[0] = input("fixture-issued-token")
        let plan = try APIImportPlan(one, current: workspace, access: access)
        _ = try await session.applyAPIPlan(plan, current: workspace)
        let stored = try await session.open()
        let data = String(decoding: try WorkspaceFile.encode(stored), as: UTF8.self)
        XCTAssertFalse(data.contains("fixture-issued-token"))
        XCTAssertFalse(data.contains("fixture-download-only"))
        let report = try await CollectionRunner.run(
            requests: stored.requests, environment: staging,
            configuration: RunConfiguration(), profiles: stored.authProfiles ?? [],
            secrets: NamedSecretResolver(catalog: stored.namedSecrets ?? [], credentials: vault),
            tlsProfiles: stored.tlsProfiles ?? [], definitions: stored.apiDefinitions ?? [])
        XCTAssertTrue(report.passed)
        let blocked = try await CollectionRunner.run(
            requests: stored.requests, environment: Environment(name: "Other"),
            configuration: RunConfiguration(), profiles: stored.authProfiles ?? [],
            secrets: NamedSecretResolver(catalog: stored.namedSecrets ?? [], credentials: vault),
            tlsProfiles: stored.tlsProfiles ?? [], definitions: stored.apiDefinitions ?? [])
        XCTAssertFalse(blocked.passed)
    }
}
