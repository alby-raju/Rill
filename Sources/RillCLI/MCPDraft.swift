import Foundation
import RillCore

/// A draft carries literal public test data. It cannot select a credential, read a
/// file, interpolate a variable or inherit a collection's authentication on save.
struct MCPDraft: Sendable {
    let request: RequestDraft
    let expires = ContinuousClock.now.advanced(by: .seconds(300))
    private typealias Object = [String: Any]

    static func tools() throws -> [Data] {
        let text: Object = ["type": "string"]
        let id: Object = ["type": "string", "format": "uuid"]
        let pairs: Object = [
            "type": "array", "maxItems": 32,
            "items": [
                "type": "object", "properties": ["name": text, "value": text],
                "additionalProperties": false, "required": ["name", "value"],
            ] as Object,
        ]
        let inputs: Object = [
            "name": text,
            "url": [
                "type": "string",
                "description":
                    "Absolute HTTPS or loopback URL without query, credentials, fragment or templates. Use query for parameters.",
            ],
            "method": ["type": "string", "enum": HTTPMethod.allCases.map(\.rawValue)] as Object,
            "query": pairs, "headers": pairs, "body": text,
            "contentType": [
                "type": "string",
                "enum": ["application/json", "text/plain", "application/x-www-form-urlencoded"],
            ] as Object,
            "expectedStatus": ["type": "integer", "minimum": 100, "maximum": 599] as Object,
            "bodyContains": text, "mockID": id,
        ]
        func tool(
            _ name: String, _ purpose: String, _ properties: Object,
            _ required: [String], write: Bool
        ) throws -> Data {
            try JSONSerialization.data(
                withJSONObject: [
                    "name": name, "description": purpose,
                    "inputSchema": [
                        "type": "object", "properties": properties,
                        "required": required, "additionalProperties": false,
                    ] as Object,
                    "annotations": [
                        "readOnlyHint": false, "destructiveHint": write,
                        "openWorldHint": false, "idempotentHint": false,
                    ],
                ] as Object, options: [.sortedKeys])
        }
        return [
            try tool(
                "preview_draft",
                "Prepare a temporary HTTP request from literal, non-secret inputs. No saved request needed. Show the requested changes. Use execute_request once with its reviewID. For a session mock include its mockID and exact listener URL. No traffic or project edits.",
                inputs, ["name", "url", "method"], write: false),
            try tool(
                "save_draft",
                "After running a temporary request, separately confirm appending it to this project. Use its draftID within five minutes. Omitting collectionID saves unfiled. Sends no HTTP requests.",
                ["draftID": id, "collectionID": id], ["draftID"], write: true),
        ]
    }

    private static func literal(_ value: JSONValue?, max: Int = 4096) throws -> String {
        guard let string = value?.string, string.utf8.count <= max, !string.contains("{{"),
            !string.utf8.contains(0)
        else { throw ReviewError.input }
        return string
    }

    private static func fields(_ value: JSONValue?, headers: Bool) throws -> [Field] {
        guard let value else { return [] }
        guard let fields = value.array, fields.count <= 32 else { throw ReviewError.input }
        var keys = Set<String>()
        return try fields.map { item in
            let name = try literal(item["name"], max: 128)
            let value = try literal(item["value"])
            guard item.object?.count == 2, MissingReviewedInput.canRequest(name),
                !headers
                    || (keys.insert(name.lowercased()).inserted && HTTPEncoding.canCombine(name)
                        && !ReviewedTraffic.blockedHeaders.contains(name.lowercased())),
                !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw ReviewError.input }
            return Field(name: name, value: value)
        }
    }

    init(_ input: JSONValue) throws {
        let allowed: Set<String> = [
            "method", "url", "name", "body", "contentType", "query", "headers", "expectedStatus",
            "bodyContains", "mockID",
        ]
        guard let object = input.object, Set(object.keys).isSubset(of: allowed) else {
            throw ReviewError.input
        }
        var draft = RequestDraft()
        draft.name = try Self.literal(input["name"], max: 64)
        draft.url = try Self.literal(input["url"], max: 8192)
        guard !draft.name.isEmpty,
            draft.name.unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0)
            }),
            let method = HTTPMethod.allCases.first(where: { $0.rawValue == input["method"]?.string }
            ),
            let url = URLComponents(string: draft.url, encodingInvalidCharacters: false),
            url.user == nil, url.password == nil, url.fragment == nil, url.query == nil,
            url.host != nil, !draft.url.contains("\\"),
            RequestPathParameters.names(in: draft.url).isEmpty
        else { throw ReviewError.input }
        draft.method = method
        draft.inheritsCollectionAuth = false
        draft.parameters = try Self.fields(input["query"], headers: false)
        draft.headers = try Self.fields(input["headers"], headers: true)
        draft.bodyMode = RequestBodyMode.none
        if let body = input["body"] {
            draft.body = try Self.literal(body, max: 256 * 1024)
            draft.bodyMode = .text
            if let type = input["contentType"] { draft.contentType = try Self.literal(type) }
            switch draft.contentType {
            case "application/json", "application/x-www-form-urlencoded":
                try ReviewedInput.validatePublicBody(
                    Data(draft.body.utf8), mediaType: draft.contentType)
            case "text/plain": break
            default: throw ReviewError.input
            }
        } else if input["contentType"] != nil {
            throw ReviewError.input
        }
        if let expected = input["expectedStatus"] {
            guard case .number(let raw) = expected, let code = Int(raw), (100...599).contains(code)
            else { throw ReviewError.input }
            draft.expectedStatus = String(code)
        }
        if let contains = input["bodyContains"] { draft.bodyContains = try Self.literal(contains) }
        request = draft
    }

    var summary: String {
        var details = [
            "Temporary request", "Query fields \(request.parameters.count)",
            "Headers \(request.headers.count)", "Body bytes \(request.body.utf8.count)",
        ]
        if !request.expectedStatus.isEmpty {
            details.append("Expect HTTP \(request.expectedStatus)")
        }
        if !request.bodyContains.isEmpty { details.append("Check response text") }
        details.append("No saved credentials.")
        return details.joined(separator: " · ")
    }

    func selection(file: URL, snapshot: Data) throws -> ReviewedSelection {
        var config = RunConfiguration()
        config.executionLimit = 1
        let plan = try ReviewedNativeRun(
            workspace: Workspace(), requests: [request],
            environment: nil, collection: nil, configuration: config, temporary: true)
        return try ReviewedSelection(
            native: plan, file: file, snapshot: snapshot,
            planID: UUID().uuidString, command: "execute_request", changes: [summary])
    }

    func save(_ input: JSONValue, file: URL, snapshot: Data, confirm: MCPTransport.Confirm)
        async throws -> Data
    {
        guard let keys = input.object?.keys, Set(keys).isSubset(of: ["draftID", "collectionID"])
        else { throw ReviewError.input }
        var workspace = try WorkspaceFile.decode(snapshot)
        var copy = request
        var target = "Unfiled"
        if input["collectionID"] != nil {
            let id = try MCPSelection(object: input).id("collectionID")
            guard let collection = workspace.collections.first(where: { $0.id == id }) else {
                throw ReviewError.input
            }
            target = "collection \(AgentReview.label(collection.name, id))"
            copy.collectionID = id
        }
        workspace.requests.append(copy)
        let edit = try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: workspace)
        guard let host = URLComponents(string: copy.url), let scheme = host.scheme,
            let name = host.host
        else { throw ReviewError.input }
        let origin = "\(scheme)://\(name):\(host.port ?? (scheme == "https" ? 443 : 80))"
        try await confirm(
            .saveDraft,
            "Save a new request “\(copy.name)” to \(target)? No traffic. This writes its literal inputs to the local project.\n\(summary)\n\(copy.method.rawValue) \(origin)"
        )
        guard expires > .now else { throw ReviewError.expired }
        return try edit.commit(to: file)
    }
}
