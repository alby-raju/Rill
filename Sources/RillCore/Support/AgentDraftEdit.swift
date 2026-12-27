import Foundation

/// One untrusted proposal, scoped to a single field of an existing request.
/// The model has no way to specify the destination, credentials, or a file.
public struct AgentDraftEdit: Sendable, Equatable {
    public enum Change: Sendable, Equatable {
        case body(String, contentType: String)
        case removeBody
        case header(String, value: String?)
        case method(HTTPMethod)
    }

    public let change: Change
    public static let allowedHeaders = [
        "Accept", "Accept-Language", "Cache-Control", "Content-Language", "Content-Type",
        "If-Match", "If-Modified-Since", "If-None-Match", "If-Unmodified-Since", "Prefer",
        "User-Agent", "X-Correlation-ID", "X-Request-ID",
    ]

    private enum Failure: LocalizedError {
        case invalid, protectedBody, protectedHeader, mediaType, unchanged

        var errorDescription: String? {
            switch self {
            case .invalid:
                "Ask for one change to a standard HTTP method, a supported header or a small JSON or text body."
            case .protectedBody:
                "Edit this payload in Workbench to preserve structured bodies, templates and saved alternatives."
            case .protectedHeader:
                "Edit this header in Workbench. Rill can only change a single enabled, unmasked header that isn’t used for authentication."
            case .mediaType:
                "The explicit Content-Type header conflicts with the proposed body. Review it in Workbench first."
            case .unchanged:
                "The request already matches this change."
            }
        }
    }

    // Only validated changes can be constructed, including by callers in the app.
    init(_ edit: JSONValue) throws {
        guard let fields = edit.object, let kind = edit["kind"]?.string else {
            throw Failure.invalid
        }
        let value = edit["value"]?.string
        switch kind {
        case "json", "text":
            guard fields.count == 2, let value, value.utf8.count <= 16 * 1024,
                !value.contains("{{"),
                value.unicodeScalars.allSatisfy({
                    !CharacterSet.controlCharacters.contains($0) || [9, 10, 13].contains($0.value)
                })
            else { throw Failure.invalid }
            if kind == "json" {
                guard (try? JSONValueParser(Data(value.utf8)).parse()) != nil else {
                    throw Failure.invalid
                }
            }
            change = .body(value, contentType: kind == "json" ? "application/json" : "text/plain")
        case "removeBody":
            guard fields.count == 1 else { throw Failure.invalid }
            change = .removeBody
        case "setHeader", "removeHeader":
            guard let name = edit["name"]?.string, HTTPEncoding.isHeaderName(name),
                let canonical = Self.allowedHeaders.first(where: {
                    $0.lowercased() == name.lowercased()
                })
            else { throw Failure.invalid }
            if kind == "setHeader" {
                guard fields.count == 3, let value, (1...1024).contains(value.utf8.count),
                    value.utf8.allSatisfy({ (32...126).contains($0) }), !value.contains("{{"),
                    value == value.trimmingCharacters(in: .whitespaces)
                else { throw Failure.invalid }
            } else if fields.count != 2 {
                throw Failure.invalid
            }
            change = .header(canonical, value: value)
        case "method":
            guard fields.count == 2,
                let method = HTTPMethod.allCases.first(where: { $0.rawValue == value })
            else { throw Failure.invalid }
            change = .method(method)
        default:
            throw Failure.invalid
        }
    }

    /// No variable expansion, credential lookup, file reads, or network access.
    public func applying(to draft: RequestDraft, profiles: [AuthenticationProfile] = []) throws
        -> RequestDraft
    {
        var next = draft
        switch change {
        case .body(let text, let type):
            try Self.checkBody(draft)
            guard !draft.contentType.contains("{{"),
                !draft.headers.contains(where: {
                    $0.enabled && $0.name.lowercased() == "content-type"
                        && $0.value.lowercased() != type
                })
            else { throw Failure.mediaType }
            next.selectBody(.text)
            next.body = text
            next.contentType = type
        case .removeBody:
            try Self.checkBody(draft)
            guard draft.bodyMode == .text || !draft.body.isEmpty else { throw Failure.unchanged }
            next.selectBody(.none)
            next.body = ""
        case .method(let method):
            guard draft.graphql == nil else { throw Failure.protectedBody }
            next.method = method
        case .header(let name, let value):
            let key = name.lowercased()
            try Self.checkHeader(key, draft: draft, profiles: profiles)
            let matches = draft.headers.indices.filter {
                draft.headers[$0].name.lowercased() == key
            }
            if let index = matches.first {
                let field = draft.headers[index]
                guard matches.count == 1, field.enabled, field.isMasked != true,
                    field.fileTextName == nil, !field.value.contains("{{")
                else { throw Failure.protectedHeader }
                if let value {
                    next.headers[index].value = value
                } else {
                    next.headers.remove(at: index)
                }
            } else if let value {
                next.headers.append(Field(name: name, value: value))
            }
        }
        guard next != draft else { throw Failure.unchanged }
        return next
    }

    private static func checkBody(_ draft: RequestDraft) throws {
        guard draft.graphql == nil, !draft.body.contains("{{"),
            draft.bodyMode == nil || draft.bodyMode == .text
                || (draft.bodyMode == RequestBodyMode.none && draft.body.isEmpty)
        else { throw Failure.protectedBody }
    }

    private static func checkHeader(
        _ key: String, draft: RequestDraft, profiles: [AuthenticationProfile]
    ) throws {
        if key == "content-type" { try checkBody(draft) }
        guard !draft.headers.contains(where: { $0.enabled && $0.name.contains("{{") }) else {
            throw Failure.protectedHeader
        }
        var names = [draft.apiKeyName ?? ""]
        if let id = draft.authProfileID {
            guard let profile = profiles.first(where: { $0.id == id }) else {
                throw Failure.protectedHeader
            }
            names.append(profile.apiKeyName)
        }
        for name in names
        where name.contains("{{")
            || name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
        {
            throw Failure.protectedHeader
        }
    }
}
