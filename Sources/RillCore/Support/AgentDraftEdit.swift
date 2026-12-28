import Foundation

/// One untrusted proposal, scoped to a single field of an existing request.
/// A proposal may name an existing TLS profile, never supply credentials, a URL or a file.
public struct AgentDraftEdit: Sendable, Equatable {
    public enum Change: Sendable, Equatable {
        case body(String, contentType: String)
        case removeBody
        case header(String, value: String?)
        case method(HTTPMethod)
        case tlsProfile(String?)
        case chooseTLSProfile
    }

    public let change: Change
    public static let allowedHeaders = [
        "Accept", "Accept-Language", "Cache-Control", "Content-Language", "Content-Type",
        "If-Match", "If-Modified-Since", "If-None-Match", "If-Unmodified-Since", "Prefer",
        "User-Agent", "X-Correlation-ID", "X-Request-ID",
    ]

    private enum Failure: LocalizedError {
        case invalid, protectedBody, protectedHeader, mediaType, unchanged
        case https, profile, unsafeTrust, restrictedTrust

        var errorDescription: String? {
            switch self {
            case .invalid:
                "Ask for one change to a method, header, text or JSON body, or saved TLS profile."
            case .https:
                "Set an HTTPS address in Workbench before configuring a TLS profile."
            case .profile:
                "Choose one saved TLS profile. If a profile is missing or has the same name as another, check TLS profiles in Workbench."
            case .unsafeTrust:
                "Choose a TLS profile that verifies the server certificate."
            case .restrictedTrust:
                "This request trusts only specific certificates. Review changes to those trusted certificates in Workbench."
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
    package init(_ edit: JSONValue) throws {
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
        case "setTLSProfile":
            guard fields.count == 2, let name = edit["name"]?.string,
                (1...256).contains(name.utf8.count),
                name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                name.rangeOfCharacter(from: .controlCharacters) == nil,
                !name.contains("{{"), !name.contains("/"), !name.contains("\\"),
                !name.contains("-----BEGIN")
            else { throw Failure.invalid }
            change = .tlsProfile(name)
        case "removeTLSProfile", "chooseTLSProfile":
            guard fields.count == 1 else { throw Failure.invalid }
            change = kind == "chooseTLSProfile" ? .chooseTLSProfile : .tlsProfile(nil)
        default:
            throw Failure.invalid
        }
    }

    /// Only the HTTPS authority may need local resolution. Never read a credential or a file.
    public func applying(
        to draft: RequestDraft, profiles: [AuthenticationProfile] = [],
        tlsProfiles: [TLSProfile] = [], environment: Environment? = nil,
        selectedTLSProfileID: UUID? = nil
    ) throws -> RequestDraft {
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
        case .tlsProfile, .chooseTLSProfile:
            let current = try Self.currentTLSProfile(draft, tlsProfiles, environment)
            let replacement: TLSProfile?
            if case .tlsProfile(let name) = change {
                replacement = try name.map { title in
                    let matches = tlsProfiles.filter {
                        $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                            .caseInsensitiveCompare(title) == .orderedSame
                    }
                    guard matches.count == 1, let match = matches.first else {
                        throw Failure.profile
                    }
                    return match
                }
            } else {
                guard let match = tlsProfiles.first(where: { $0.id == selectedTLSProfileID })
                else { throw Failure.profile }
                replacement = match
            }
            try Self.checkTLSChange(from: current, to: replacement)
            next.tlsProfileID = replacement?.id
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

    /// Local choices only. An unnamed proposal never picks a profile on the user's behalf.
    public func tlsChoices(
        for draft: RequestDraft, profiles: [TLSProfile], environment: Environment? = nil
    ) throws -> [TLSProfile] {
        guard case .chooseTLSProfile = change else { throw Failure.invalid }
        let current = try Self.currentTLSProfile(draft, profiles, environment)
        return profiles.filter {
            $0.id != draft.tlsProfileID && (try? Self.checkTLSChange(from: current, to: $0)) != nil
        }
    }

    private static func currentTLSProfile(
        _ draft: RequestDraft, _ profiles: [TLSProfile], _ environment: Environment?
    ) throws -> TLSProfile? {
        guard let origin = AgentMessageInput.currentOrigin(draft, environment: environment),
            URLComponents(string: origin)?.scheme?.lowercased() == "https"
        else { throw Failure.https }
        guard Set(profiles.map(\.id)).count == profiles.count else { throw Failure.profile }
        guard let id = draft.tlsProfileID else { return nil }
        guard let current = profiles.first(where: { $0.id == id }) else { throw Failure.profile }
        return current
    }

    private static func checkTLSChange(from current: TLSProfile?, to next: TLSProfile?) throws {
        if let next {
            guard next.mode != .insecure else { throw Failure.unsafeTrust }
            guard next.identityReference?.isEmpty != true else {
                throw TLSError.unavailableIdentity
            }
            _ = try TLSProfiles.selected(next.id, from: [next])
        }
        // A saved private CA policy must not silently become system or broader trust.
        if let current, current.mode == .custom, !current.includeSystemRoots {
            guard let next, next.mode == .custom, !next.includeSystemRoots,
                next.anchors.allSatisfy(current.anchors.contains)
            else { throw Failure.restrictedTrust }
        }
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
