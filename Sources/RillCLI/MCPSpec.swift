import Foundation
import RillCore

/// A single, immutable source revision. A replacement gets fresh operation IDs and sign-in state.
struct MCPSpec: Sendable {
    let api: APIDefinition
    let settings: MCPSpecSettings
    private let vault = MCPSpecVault()
    private let preset: APISignIn?
    private let missingServer: String?
    func forget() async { await vault.forget() }

    init(_ api: APIDefinition, settings: MCPSpecSettings, missingServer: String? = nil) throws {
        self.missingServer = settings.server ?? missingServer
        self.api = api
        self.settings = settings
        // Host credentials can identify exactly one scheme and scope set on the pinned origin.
        var matches = Set<APISignIn>()
        if let kind = settings.auth {
            for op in api.operations {
                let server =
                    op.request.url.hasPrefix("{{base_url}}") ? self.missingServer : op.request.url
                guard let server, (try? settings.permitted(server)) != nil else { continue }
                for method in op.signIns.joined()
                where method.kind == kind
                    && (settings.scheme == nil || method.name == settings.scheme)
                {
                    matches.insert(method)
                }
            }
        }
        preset = matches.count == 1 ? matches.first : nil
    }

    private struct Option: Encodable {
        let index: Int
        let methods: [String]
        let schemes: [String]
        let available: Bool
    }

    private func available(_ methods: [APISignIn]) -> Bool {
        methods.allSatisfy { method in
            if method.kind == .apiKey {
                guard let key = method.key, key.utf8.count <= 128, HTTPEncoding.isHeaderName(key),
                    ![
                        "host", "cookie", "set-cookie", "content-length", "transfer-encoding",
                        "connection", "proxy-authorization", "trailer", "upgrade", "te",
                    ].contains(key.lowercased())
                else { return false }
            }
            return settings.native || method == preset
        }
    }

    private func origin(_ op: APIOperation) throws -> String {
        if op.request.url.hasPrefix("{{base_url}}") {
            guard let server = missingServer else { throw MCPSpecIssue.destination }
            return try settings.permitted(server)
        }
        return try settings.permitted(op.request.url)
    }

    func list(_ args: JSONValue) throws -> Data {
        guard let fields = args.object, Set(fields.keys).isSubset(of: ["offset"]) else {
            throw ReviewError.input
        }
        var offset = 0
        if let value = args["offset"] {
            guard case .number(let text) = value, let index = Int(text),
                (0...api.operations.count).contains(index)
            else { throw ReviewError.input }
            offset = index
        }
        struct Row: Encodable {
            let requestID: UUID
            let name: String
            let method: String
            let authenticationRequired: Bool
            let authentication: String?
            let origin: String?
            let signInOptions: [Option]
            let pathInputs: [String]
            let queryInputs: [String]
            let needsServer: Bool
            let setupWarnings: Int
            let bodySource: String?
        }
        struct Page: Encodable {
            let kind = "rill.spec-targets"
            let schemaVersion = 1
            let sendsRequests = false
            let summary: APIImportSummary
            let requests: [Row]
            let nextOffset: Int?
        }
        let rows = api.operations.dropFirst(offset).prefix(25).enumerated().map { index, op in
            let draft = op.request
            let name =
                op.operationID
                ?? (draft.name == op.key ? "Operation \(offset + index + 1)" : draft.name)
            let target = try? origin(op)
            let options = op.signIns.enumerated().map { index, methods in
                Option(
                    index: index, methods: methods.map { RunConsole.label($0.title, limit: 80) },
                    schemes: methods.map { RunConsole.label($0.name, limit: 48) },
                    available: target?.hasPrefix("https://") == true && available(methods))
            }
            return Row(
                requestID: draft.id, name: RunConsole.label(name, limit: 96),
                method: draft.method.rawValue, authenticationRequired: op.needsAuthentication,
                authentication: draft.auth == .none ? nil : draft.auth.rawValue,
                origin: target, signInOptions: options,
                pathInputs: Array(
                    op.pathValues.keys.filter(MissingReviewedInput.canRequest).sorted().prefix(50)),
                queryInputs: Array(
                    draft.parameters.filter(\.enabled).map(\.name).filter(
                        MissingReviewedInput.canRequest
                    ).prefix(50)),
                needsServer: draft.url.hasPrefix("{{base_url}}") && missingServer == nil,
                setupWarnings: op.gaps.count,
                bodySource: op.bodySource?.rawValue)
        }
        let end = offset + rows.count
        return try JSONEncoder().encode(
            Page(
                summary: api.summary, requests: rows,
                nextOffset: end < api.operations.count ? end : nil))
    }

    private func operation(_ args: JSONValue) throws -> APIOperation {
        let id = try MCPSelection(object: args).id("requestID")
        guard let op = api.operations.first(where: { $0.request.id == id })
        else { throw ReviewError.input }
        return op
    }

    func check(_ args: JSONValue) throws -> (Data, Bool) {
        guard args.object?.count == 1 else { throw ReviewError.input }
        let op = try operation(args)
        let report = try api.checkOperation(op.key)
        struct Result: Encodable {
            let kind = "rill.spec-example"
            let schemaVersion = 1
            let sendsRequests = false
            let requestID: UUID
            let sampleStatus: Int?
            let passed: Bool
            let checks: [CheckResult]
        }
        let result = Result(
            requestID: op.request.id, sampleStatus: report.status,
            passed: report.passed, checks: Array(report.checks.prefix(100)))
        return (try JSONEncoder().encode(result), !report.passed)
    }

    private func methods(_ op: APIOperation, args: JSONValue) throws -> [APISignIn] {
        if let choice = args["signInOption"] {
            guard case .number(let raw) = choice, let index = Int(raw),
                op.signIns.indices.contains(index)
            else { throw ReviewError.input }
            let methods = op.signIns[index]
            guard available(methods) else { throw MCPSpecIssue.credentials }
            return methods
        }
        guard op.needsAuthentication else { return [] }
        let options = op.signIns.filter(available)
        guard options.count <= 1 else { throw MCPSpecIssue.ambiguous }
        guard let option = options.first else {
            if op.signIns.isEmpty { throw MCPSpecIssue.inputs }
            if settings.auth != nil, preset == nil, settings.scheme == nil {
                throw MCPSpecIssue.ambiguous
            }
            throw MCPSpecIssue.credentials
        }
        return option
    }

    private struct Example {
        let sample: APIOperation
        let target: String
        let methods: [APISignIn]
        let supplied: Int
    }

    private func prepare(_ args: JSONValue) throws -> Example {
        guard let fields = args.object,
            Set(fields.keys).isSubset(of: ["requestID", "signInOption", "path", "query"])
        else { throw ReviewError.input }
        let op = try operation(args)
        let target = try origin(op)
        let methods = try methods(op, args: args)
        guard methods.isEmpty || target.hasPrefix("https://") else {
            throw MCPSpecIssue.destination
        }
        var setup = APIRequestSetup(op)
        if setup.server.hasPrefix("{{base_url}}"), let server = missingServer {
            setup.server = server
        }
        var supplied = Set<String>()
        for location in ["path", "query"] {
            guard let entries = args[location] else { continue }
            guard let values = entries.object, values.count <= 50 else { throw MCPSpecIssue.inputs }
            for (name, value) in values {
                guard MissingReviewedInput.canRequest(name), let text = value.string,
                    (1...4096).contains(text.utf8.count), !text.contains("{{"),
                    !text.contains(where: { $0.isNewline })
                else { throw MCPSpecIssue.inputs }
                if location == "path" {
                    guard setup.pathValues[name] != nil else { throw MCPSpecIssue.inputs }
                    setup.pathValues[name] = text
                } else {
                    let indices = setup.parameters.indices.filter {
                        setup.parameters[$0].enabled && setup.parameters[$0].name == name
                    }
                    guard indices.count == 1, let i = indices.first else {
                        throw MCPSpecIssue.inputs
                    }
                    setup.parameters[i].value = text
                }
                supplied.insert("Review generated required " + location + " parameter: " + name)
            }
        }
        let gaps = op.requiredSetup(signedIn: !methods.isEmpty)
        guard
            gaps.allSatisfy({
                supplied.contains($0)
                    || (!op.needsAuthentication && $0.hasPrefix("Multiple authentication"))
            })
        else { throw MCPSpecIssue.inputs }
        let example = try api.preparedExample(setup)
        guard let sample = example.operations.first else { throw ReviewError.input }
        var draft = sample.request
        draft.auth = .none
        draft.username = ""
        let values =
            [draft.url, draft.body, draft.contentType]
            + (draft.headers + draft.parameters + (draft.formFields ?? [])).flatMap {
                [$0.name, $0.value]
            }
        guard !values.contains(where: { $0.contains("{{") }),
            try settings.permitted(draft.url) == target
        else { throw MCPSpecIssue.inputs }
        // Check the original wire input without any access to local credentials.
        try ReviewedInput.validatePublicRequest(draft, environment: nil)
        return Example(sample: sample, target: target, methods: methods, supplied: supplied.count)
    }

    static let groupSize = ReviewedNativeRun.specGroupSize

    func preview(_ args: JSONValue, grouped: Bool, file: URL?, snapshot: Data) throws
        -> ReviewedSelection
    {
        let entries: [JSONValue]
        if grouped {
            guard args.object?.count == 1, let items = args["requests"]?.array,
                Self.groupSize.contains(items.count)
            else { throw MCPSpecIssue.group }
            entries = items
        } else {
            entries = [args]
        }
        let examples = try entries.map(prepare)
        guard let first = examples.first else { throw MCPSpecIssue.group }
        let target = first.target
        let methods = examples.first(where: { !$0.methods.isEmpty })?.methods ?? []
        guard Set(examples.map { $0.sample.request.id }).count == examples.count,
            examples.allSatisfy({ item in
                item.target == target && (item.methods.isEmpty || item.methods == methods)
                    && (!grouped || [.GET, .HEAD].contains(item.sample.request.method))
            })
        else { throw MCPSpecIssue.group }

        var workspace = try api.reviewedExamples(examples.map(\.sample))
        if let tls = settings.tls { workspace.tlsProfiles = [tls] }
        let requests = try examples.map { example -> RequestDraft in
            guard
                var request = workspace.requests.first(where: { $0.id == example.sample.request.id }
                )
            else { throw ReviewError.input }
            if grouped, let name = example.sample.operationID { request.name = name }
            request.auth = .none
            request.username = ""
            request.tlsProfileID = settings.tls?.id
            try Self.apply(example.methods, to: &request)
            return request
        }
        workspace.requests = requests
        var details = ["Check the destination and test data before sending."]
        let supplied = examples.reduce(0) { $0 + $1.supplied }
        if supplied > 0 { details.append("Supplied path or query values · \(supplied)") }
        for method in methods {
            details.append(
                "Local sign-in · " + RunConsole.label(method.title, limit: 64) + " · "
                    + RunConsole.label(method.name, limit: 48)
                    + (method.location == .query ? " (key in URL, may be logged)" : ""))
        }
        var config = RunConfiguration()
        config.executionLimit = requests.count
        config.stopOnFailure = !grouped
        let run = try ReviewedNativeRun(
            workspace: workspace, requests: requests, environment: nil, collection: nil,
            configuration: config, temporary: true)
        return try ReviewedSelection(
            native: run, file: file, snapshot: snapshot,
            planID: UUID().uuidString, command: grouped ? "execute_requests" : "execute_request",
            changes: details,
            specSecrets: { [vault, preset] in
                try await vault.resolver(origin: target, methods: methods, preset: preset)
            })
    }

    private static func apply(_ methods: [APISignIn], to request: inout RequestDraft) throws {
        for (index, method) in methods.enumerated() {
            let reference = "{{secret:ACCESS_\(index)}}"
            if index == 0 {
                request.auth = method.kind
                request.username = method.kind == .basic ? "{{secret:ACCESS_USER}}" : ""
                request.apiKeyName = method.key
                request.apiKeyLocation = method.location
                request.credential = reference
            } else if let key = method.key, method.location == .header {
                request.headers.append(Field(name: key, value: reference))
            } else {
                throw MCPSpecIssue.inputs
            }
        }
    }
}
