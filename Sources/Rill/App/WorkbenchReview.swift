#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static var reviewTLSProfiles: [TLSProfile] {
            var trusted = TLSProfile()
            trusted.name = "System certificates"
            var test = TLSProfile()
            test.name = "Test"
            test.mode = .insecure
            return [trusted, test]
        }

        static func seedReviewEnvironments(_ store: WorkbenchStore, base: String) throws {
            var workspace = store.workspace
            var shared = RillCore.Environment(name: "Shared")
            shared.isDefault = true
            shared.color = "blue"
            shared.variables = [
                Field(name: "apiVersion", value: "v1"), Field(name: "pageSize", value: "25"),
            ]
            workspace.environments = [shared]
            workspace.selectedEnvironmentID = nil
            for (name, color, region) in [
                ("Development", "green", "local"), ("Staging", "purple", "test"),
                ("Production", "red", "demo"),
            ] {
                let mode: EnvironmentInheritance =
                    name == "Production" ? .pinned(shared.id) : .workspaceDefault
                let id = try SharedVariables.createEnvironment(
                    named: name, inheritance: mode, in: &workspace)
                let i = workspace.environments.count - 1
                workspace.environments[i].color = color
                var token = Field(name: "apiToken", value: "demo-" + region)
                token.isMasked = true
                workspace.environments[i].variables = [
                    Field(name: "baseUrl", value: base), Field(name: "region", value: region),
                    token,
                ]
                if name == "Development" { workspace.selectedEnvironmentID = id }
            }
            store.workspace = workspace
        }

        /// The review bundle has a separate identifier, an ephemeral workspace and a
        /// loopback-only server. Even the example called Production stays on this Mac.
        static func prepareWorkbenchReview(_ store: WorkbenchStore, server: MockServer) async throws
        {
            guard isRendering, !store.allowsLocalSpaces, preferences !== UserDefaults.standard
            else { throw fail("Review requires a disposable workspace") }
            var localHealth = MockRoute()
            localHealth.method = .POST
            localHealth.path = "/health"
            localHealth.body = #"{"healthy":true}"#
            try await connectCollectionFixture(
                store, server: server, payments: true, additionalRoutes: [localHealth])
            guard let first = store.workspace.requests.first,
                let url = URL(string: first.url),
                url.host == "127.0.0.1" || url.host == "localhost", let port = url.port
            else { throw fail("Missing local fixture") }
            let base = "http://\(url.host ?? "127.0.0.1"):\(port)"
            try seedReviewEnvironments(store, base: base)
            var workspace = store.workspace
            workspace.name = "Rill preview"
            workspace.requests[0].url = "{{baseUrl}}/{{apiVersion}}/customers"
            var health = RequestDraft(collectionID: first.collectionID)
            health.name = "Local health check"
            health.method = .POST
            health.url = base + "/health"
            health.expectedStatus = "200"
            workspace.requests.append(health)
            workspace.tlsProfiles = reviewTLSProfiles
            var profile = AuthenticationProfile()
            profile.name = "Sample service"
            profile.secretName = "preview_access"
            workspace.authProfiles = [profile]
            workspace.namedSecrets = [NamedSecret(name: "preview_access")]
            var route = MockRoute()
            route.path = "/v1/customers"
            route.body = #"{"ok":true}"#
            workspace.mockProjects = [MockProject(name: "Store API", routes: [route])]
            let spec = """
                openapi: 3.1.0
                info: {title: Store API, version: '1.0'}
                servers: [{url: '\(base)'}]
                paths:
                  /v1/customers:
                    get:
                      summary: List customers
                      operationId: listCustomers
                      responses:
                        '200':
                          description: Success
                          content:
                            application/json:
                              schema: {type: object, properties: {ok: {type: boolean}}, required: [ok]}
                              example: {ok: true}
                  /v1/orders:
                    get:
                      summary: List orders
                      operationId: listOrders
                      responses:
                        '200': {description: Success}
                """
            let definition = try APIDefinitionLoader.parse(
                Data(spec.utf8), location: "Store API.yaml")
            workspace.apiDefinitions = [definition.source]
            try WorkspaceFile.validate(workspace)
            store.workspace = workspace
            store.selection = first.id
            if AgentSettings.deviceIssue == nil { AgentSettings.shared.provider = .device }
            store.showToolBrowser = true
        }
    }
#endif
