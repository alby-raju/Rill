import Foundation
import RillCore

/// Inputs are literal, non-secret values for one request. Never mutate the shared
/// environment or substitute client strings into a host, credential or header.
enum MCPRunInputs {
    static var schema: [String: Any] {
        [
            "type": "array", "minItems": 1, "maxItems": 32,
            "description":
                "One-run, non-secret values. Ask the user for missing inputs. Use exact request IDs. Never send credential values.",
            "items": [
                "type": "object", "additionalProperties": false,
                "required": ["requestID", "location", "name", "value"],
                "properties": [
                    "requestID": ["type": "string", "format": "uuid"],
                    "location": ["type": "string", "enum": ["path", "query", "variable"]],
                    "name": ["type": "string", "maxLength": 128],
                    "value": ["type": "string", "maxLength": 4096],
                ],
            ],
        ]
    }

    static func apply(
        _ supplied: JSONValue?, requests: inout [RequestDraft],
        environment: RillCore.Environment?, workspace: Workspace
    ) throws -> [String] {
        guard let supplied else { return [] }
        guard let rows = supplied.array, (1...32).contains(rows.count) else {
            throw ReviewError.input
        }
        var used = Set<String>()
        var changes: [String] = []
        for row in rows {
            guard row.object?.count == 4, let raw = row["requestID"]?.string,
                let id = UUID(uuidString: raw),
                let index = requests.firstIndex(where: { $0.id == id }),
                let key = row["name"]?.string, MissingReviewedInput.canRequest(key),
                let place = row["location"]?.string, let value = row["value"]?.string,
                value.utf8.count <= 4096, !value.contains("{{"), !value.contains("}}"),
                !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                used.insert("\(index)/\(place)/\(key)").inserted
            else { throw ReviewError.input }
            var draft = requests[index]
            let effective = try AuthenticationProfiles.applying(
                to: draft, profiles: workspace.authProfiles ?? [])
            if effective.auth == .apiKey && effective.apiKeyLocation == .query,
                let apiKey = effective.apiKeyName,
                apiKey.caseInsensitiveCompare(key) == .orderedSame
            {
                throw ReviewError.input
            }
            switch place {
            case "path":
                guard RequestPathParameters.names(in: draft.url).contains(key),
                    ReviewedInputDescriptor.usableSegment(value)
                else { throw MCPInputUnavailable(request: draft, environment: environment) }
                var fields = draft.pathParameters ?? []
                try set(key, value, in: &fields)
                draft.pathParameters = fields
            case "query":
                guard
                    try MissingReviewedInput.allowsQuery(
                        key, request: draft, definitions: workspace.apiDefinitions ?? [])
                else { throw MCPInputUnavailable(request: draft, environment: environment) }
                guard
                    URLComponents(string: draft.url)?.queryItems?.contains(where: { $0.name == key }
                    ) != true
                else { throw ReviewError.input }
                try set(key, value, in: &draft.parameters)
            case "variable":
                // A one-run value belongs to this request, even in a collection.
                guard
                    environment?.variables.contains(where: { $0.name == key && $0.isMasked == true }
                    ) != true,
                    !requests.contains(where: {
                        $0.extractions?.contains(where: { $0.variable == key }) == true
                    })
                else { throw ReviewError.input }
                try replaceVariable(key, value, in: &draft, environment: environment)
            default: throw ReviewError.input
            }
            requests[index] = draft
            changes.append(
                "One run only · step \(index + 1) · \(place) \(key) · \(value.utf8.count) bytes")
        }
        return changes
    }

    private static func set(_ name: String, _ value: String, in fields: inout [Field]) throws {
        let matches = fields.indices.filter { fields[$0].name == name }
        guard matches.count <= 1 else { throw ReviewError.input }
        if let index = matches.first {
            guard fields[index].isMasked != true else { throw ReviewError.input }
            fields[index].value = value
            fields[index].enabled = true
        } else {
            fields.append(Field(name: name, value: value))
        }
    }

    private static func replaceVariable(
        _ name: String, _ value: String, in draft: inout RequestDraft,
        environment: RillCore.Environment?
    ) throws {
        var replaced = false
        let url = draft.url
        guard !ReviewedInputDescriptor.originVariables(url).contains(name) else {
            throw ReviewError.input
        }
        var previous = url.startIndex
        var updated = ""
        let encoded = HTTPEncoding.component(value)
        for segment in ReviewedInputDescriptor.pathSegments(url)
        where ReviewedInputDescriptor.variableName(String(segment)) == name {
            guard ReviewedInputDescriptor.usableSegment(value) else { throw ReviewError.input }
            updated += url[previous..<segment.startIndex]
            updated += encoded
            guard updated.utf8.count <= ResourceLimits.workspaceBytes else {
                throw ReviewError.input
            }
            previous = segment.endIndex
            replaced = true
        }
        if replaced { draft.url = updated + url[previous...] }
        func replace(in fields: inout [Field]) throws {
            for i in fields.indices
            where fields[i].enabled && ReviewedInputDescriptor.variableName(fields[i].value) == name
            {
                guard fields[i].isMasked != true, MissingReviewedInput.canRequest(fields[i].name)
                else {
                    throw ReviewError.input
                }
                fields[i].value = value
                replaced = true
            }
        }
        try replace(in: &draft.parameters)
        if var paths = draft.pathParameters {
            try replace(in: &paths)
            draft.pathParameters = paths
        }
        if var form = draft.formFields {
            try replace(in: &form)
            draft.formFields = form
        }
        guard replaced else { throw MCPInputUnavailable(request: draft, environment: environment) }
    }
}
