import Foundation
import RillCore

/// Host policy. No tool argument can select a file, a secret name or a trust store.
struct MCPSpecSettings: Sendable {
    let native: Bool
    let server: String?
    let origin: String?
    let tls: TLSProfile?
    let auth: AuthKind?
    let scheme: String?
    let downloadBearer: Bool

    init(_ arguments: [String], native: Bool) throws {
        self.native = native
        var options: [String: String] = [:]
        var args = arguments[...]
        while let key = args.popFirst() {
            guard ["--server", "--ca", "--auth", "--scheme", "--spec-bearer"].contains(key),
                options[key] == nil
            else { throw ReviewError.input }
            if key == "--spec-bearer" {
                options[key] = "yes"
                continue
            }
            guard let value = args.popFirst(), !value.isEmpty, !value.hasPrefix("-") else {
                throw ReviewError.input
            }
            options[key] = value
        }
        server = options["--server"]
        origin = try server.map(Self.checkedOrigin)
        scheme = options["--scheme"]
        downloadBearer = options["--spec-bearer"] != nil
        switch options["--auth"] {
        case "bearer": auth = .bearer
        case "basic": auth = .basic
        case "api-key": auth = .apiKey
        case nil: auth = nil
        default: throw ReviewError.input
        }
        guard scheme == nil || auth != nil,
            (auth == nil && !downloadBearer && options["--ca"] == nil)
                || origin?.hasPrefix("https://") == true
        else { throw ReviewError.input }
        if let path = options["--ca"] {
            var trust = TLSProfile()
            trust.name = "Local API CA"
            trust.mode = .custom
            trust.anchors = [
                try TLSProfiles.certificateData(
                    TLSProfiles.readFile(URL(fileURLWithPath: path), maximum: 1024 * 1024))
            ]
            tls = trust
        } else {
            tls = nil
        }
    }

    static func checkedOrigin(_ value: String) throws -> String {
        guard !value.contains("#"), !value.contains("{{"),
            let location = try? APISpecLocation(value, mode: .document),
            let url = URL(string: location.origin), let host = url.host?.lowercased(),
            location.secure || ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host),
            (try? RunServer(location.origin)) != nil
        else { throw MCPSpecIssue.destination }
        let port = url.port ?? (location.secure ? 443 : 80)
        return (location.secure ? "https://" : "http://") + host + ":\(port)"
    }

    func permitted(_ value: String) throws -> String {
        let actual = try Self.checkedOrigin(value)
        guard origin == nil || origin == actual else { throw MCPSpecIssue.destination }
        return actual
    }

    func open(_ object: JSONValue, confirm: MCPTransport.Confirm) async throws -> MCPSpec {
        guard let fields = object.object else { throw ReviewError.input }
        if let text = object["document"]?.string {
            guard Set(fields.keys).isSubset(of: ["document", "server"]),
                text.utf8.count <= 512 * 1024
            else { throw ReviewError.input }
            let api = try APIDefinitionLoader.parse(Data(text.utf8), location: "attached.yaml")
            if object["server"] != nil {
                guard server == nil, let address = object["server"]?.string,
                    api.operations.contains(where: { $0.request.url.hasPrefix("{{base_url}}") })
                else { throw ReviewError.input }
                _ = try permitted(address)
                return try MCPSpec(api, settings: self, missingServer: address)
            }
            return try MCPSpec(api, settings: self)
        }
        guard Set(fields.keys).isSubset(of: ["url", "mode", "downloadBearer"]),
            let value = object["url"]?.string,
            object["downloadBearer"] == nil || object["downloadBearer"]?.bool != nil
        else { throw ReviewError.input }
        let mode: APISpecLocation.Mode
        switch object["mode"]?.string {
        case "application": mode = .application
        case "document": mode = .document
        case "automatic": mode = .automatic
        case nil where object["mode"] == nil: mode = .automatic
        default: throw ReviewError.input
        }
        let target = try permitted(value)
        let plan = try APISpecLocation(value, mode: mode)
        let signed = object["downloadBearer"]?.bool == true
        guard !signed || (mode == .document && plan.secure && (downloadBearer || native)) else {
            throw MCPSpecIssue.download
        }
        var lines = [
            "Load an API spec from \(target)? Up to \(plan.urls.count) GET requests, no redirects. This replaces the current spec, sign-ins and plans.",
            signed ? "Use a separate local download token." : "No credentials.",
            tls == nil ? "System trust." : "Use the configured private CA.",
        ]
        lines += plan.urls
        let review = lines.joined(separator: "\n")
        guard review.utf8.count <= 4096,
            review.unicodeScalars.allSatisfy({ $0.value == 10 || (32...126).contains($0.value) })
        else { throw ReviewError.input }
        try await confirm(.downloadSpec, review)
        try Task.checkCancellation()
        var login: APIDocumentSignIn?
        if signed {
            var signIn = APIDocumentSignIn()
            signIn.kind = .bearer
            if downloadBearer {
                signIn.input.value =
                    ProcessInfo.processInfo.environment["RILL_MCP_SPEC_TOKEN"] ?? ""
            } else {
                signIn.input = try await LocalRunConsent.specSignIn(
                    target: target, method: signIn.method, download: true)
            }
            guard (try? signIn.input.normalized(for: signIn.method)) != nil else {
                throw MCPSpecIssue.download
            }
            login = signIn
        }
        let api = try await plan.fetch(tls: tls, signIn: login)
        return try MCPSpec(api, settings: self)
    }
}

enum MCPSpecIssue: Error {
    case noSource, destination, credentials, ambiguous, download, inputs, group
    var failure: MCPToolFailure {
        let text: String
        let recovery: String
        switch self {
        case .noSource:
            text = "Use open_spec with a public spec document or an application URL first."
            recovery = "openSpec"
        case .destination:
            text =
                "Check the server. Use HTTPS or a public example on loopback. A configured --server restricts the host and port. Supply --server for a file missing its base address."
            recovery = "checkServer"
        case .credentials:
            text =
                "Sign in locally. Use --native-approval on a Mac or bind --server and --auth in the MCP launch settings. Never send credentials in chat. Check the local credential source before a new review."
            recovery = "configureCredentials"
        case .ambiguous:
            text =
                "Choose one available signInOption from list_targets. For ambiguous host credentials, select the security scheme locally with --scheme."
            recovery = "listTargets"
        case .download:
            text =
                "Use an exact HTTPS document URL and the separate local download token. Never supply tokens in chat."
            recovery = "configureCredentials"
        case .group:
            text =
                "Choose 2–10 different GET or HEAD operations on one server with the same sign-in. Public checks can join without credentials. Preview writes separately."
            recovery = "listTargets"
        case .inputs:
            text =
                "Check the documented operation inputs. Supply only non-secret path or query values. Unsupported security requirements need a configured local project."
            recovery = "checkInputs"
        }
        return MCPToolFailure(code: "specSetup", recovery: recovery, message: text, requestsSent: 0)
    }
}

/// One vault per loaded definition. A separate key for every origin, scheme and scope set.
/// No global Keychain or ambient RILL_SECRET_* fallback for temporary API requests.
actor MCPSpecVault {
    private struct Key: Hashable {
        let origin: String
        let method: APISignIn
    }
    private var values: [Key: APIAccessInput] = [:]

    func forget() { values.removeAll() }

    func resolver(origin: String, methods: [APISignIn], preset: APISignIn?) async throws
        -> NamedSecretResolver
    {
        var variables: [String: String] = [:]
        var staged: [Key: APIAccessInput] = [:]
        for (index, method) in methods.enumerated() {
            let key = Key(origin: origin, method: method)
            var input = APIAccessInput()
            if let saved = values[key] {
                input = saved
            } else if method == preset {
                let env = ProcessInfo.processInfo.environment
                switch method.kind {
                case .basic:
                    input.username = env["RILL_MCP_USERNAME"] ?? ""
                    input.value = env["RILL_MCP_PASSWORD"] ?? ""
                case .bearer: input.value = env["RILL_MCP_TOKEN"] ?? ""
                case .apiKey: input.value = env["RILL_MCP_API_KEY"] ?? ""
                default: throw MCPSpecIssue.credentials
                }
            } else {
                input = try await LocalRunConsent.specSignIn(
                    target: origin, method: method, download: false)
            }
            guard let secret = try? input.normalized(for: method) else {
                throw MCPSpecIssue.credentials
            }
            variables["RILL_SECRET_ACCESS_\(index)"] = secret
            if method.kind == .basic { variables["RILL_SECRET_ACCESS_USER"] = input.username }
            staged[key] = input
        }
        try Task.checkCancellation()
        values.merge(staged) { _, next in next }
        return NamedSecretResolver(catalog: [], processEnvironment: variables)
    }
}
