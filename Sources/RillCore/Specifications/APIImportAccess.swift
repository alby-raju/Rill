import Foundation

/// Names and scopes in the security requirement matter even if two schemes use Bearer.
public struct APISignIn: Hashable, Sendable {
    public let name: String
    public let kind: AuthKind
    public let key: String?
    public let location: APIKeyLocation?
    public let scopes: [String]

    public init(
        name: String, kind: AuthKind, key: String? = nil, location: APIKeyLocation? = nil,
        scopes: [String] = []
    ) {
        self.name = name
        self.kind = kind
        self.key = key
        self.location = location
        self.scopes = scopes
    }

    public var title: String {
        if let key, let location { return "\(key) · \(location.rawValue)" }
        return kind == .basic ? "Username and password" : kind.rawValue
    }

    public func matches(_ profile: AuthenticationProfile) -> Bool {
        kind == profile.kind
            && (kind != .apiKey || key == nil
                || (key == profile.apiKeyName && location == profile.apiKeyLocation))
    }

    static func options(
        _ security: [JSONValue], schemes: [String: JSONValue],
        resolve: (JSONValue) throws -> JSONValue
    ) throws -> [[APISignIn]] {
        guard security.count <= 128 else { throw SchemaError.limit }
        var options: [[APISignIn]] = []
        for entry in security {
            guard let group = entry.object, !group.isEmpty, group.count <= 8 else { continue }
            var methods: [APISignIn] = []
            for name in group.keys.sorted() {
                guard let raw = schemes[name], let scopes = group[name]?.array,
                    scopes.allSatisfy({ $0.string != nil })
                else { break }
                let scheme = try resolve(raw)
                let kind: AuthKind
                var key: String?
                var location: APIKeyLocation?
                switch scheme["type"]?.string {
                case "basic": kind = .basic
                case "http" where scheme["scheme"]?.string?.lowercased() == "basic": kind = .basic
                case "oauth2", "openIdConnect": kind = .bearer
                case "http" where scheme["scheme"]?.string?.lowercased() == "bearer": kind = .bearer
                case "apiKey":
                    kind = .apiKey
                    guard let field = scheme["name"]?.string, HTTPEncoding.isHeaderName(field),
                        let placement = scheme["in"]?.string,
                        ["header", "query"].contains(placement)
                    else { continue }
                    key = field
                    location = placement == "header" ? .header : .query
                default: continue
                }
                methods.append(
                    Self(
                        name: name, kind: kind, key: key, location: location,
                        scopes: scopes.compactMap(\.string).sorted()))
            }
            guard methods.count == group.count else { continue }
            // RequestDraft owns one Authorization or query credential. Additional header keys
            // can be represented by masked Keychain references without flattening AND into OR.
            methods.sort { $0.location != .header && $1.location == .header }
            guard methods.dropFirst().allSatisfy({ $0.location == .header }) else { continue }
            let slots = methods.map { $0.key?.lowercased() ?? "authorization" }
            guard Set(slots).count == slots.count, !options.contains(methods) else { continue }
            options.append(methods)
        }
        return options
    }
}

public struct APIAccessScope: Codable, Equatable, Sendable {
    public let origin: String
    public let environmentIDs: [UUID]?
    public let collectionID: UUID
    let authProfileID: UUID?
    let tlsProfileID: UUID?
    let extraHeaders: [Field]

    func check(_ url: URL?, collection: UUID?, environment: UUID?) throws {
        guard let url, HTTPSOrigin(url: url)?.displayOrigin == origin else {
            throw APIAccessError.server
        }
        guard collectionID == collection else { throw APIAccessError.collection }
        if let environmentIDs, environment.map(environmentIDs.contains) != true {
            throw APIAccessError.environment
        }
    }
}

public enum APIAccessError: LocalizedError {
    case server, collection, environment, incomplete, incompatible, stale, unsafeKey
    public var errorDescription: String? {
        switch self {
        case .server:
            "This sign-in or certificate belongs to a different HTTPS server. Restore the original address or clear imported access in Auth."
        case .collection:
            "This request moved to another collection. Return it to its collection or clear imported access in Auth."
        case .environment:
            "Select an environment chosen during import, or clear imported access in Auth."
        case .incomplete: "Complete the sign-in fields for this option or choose Set up later."
        case .incompatible:
            "Check the selected sign-in and certificate. A saved setting may have changed."
        case .stale: "The requests or their servers changed. Review access again."
        case .unsafeKey:
            "This API key conflicts with another header or a transport setting. Review it manually in Auth."
        }
    }
}

/// In-memory input only. Workspace records contain identifiers, never the typed value.
public struct APIAccessInput: Sendable {
    public var customKey = ""
    public var customLocation: APIKeyLocation = .header
    public var username = ""
    public var value = ""
    public var savedID: UUID?
    public init() {}
    public var empty: Bool {
        value.isEmpty && username.isEmpty && customKey.isEmpty && savedID == nil
    }

    package func normalized(for method: APISignIn) throws -> String {
        guard !value.isEmpty, value.utf8.count <= 1024 * 1024,
            !value.contains("\r"), !value.contains("\n"), !value.contains("{{"),
            method.kind != .basic
                || (!username.isEmpty && !username.contains(":") && !username.contains("{{"))
        else { throw APIAccessError.incomplete }
        guard method.kind == .bearer else { return value }
        let text = value.trimmingCharacters(in: .whitespaces)
        let token = text.lowercased().hasPrefix("bearer ") ? String(text.dropFirst(7)) : text
        guard !token.isEmpty, !token.contains(where: \.isWhitespace) else {
            throw APIAccessError.incomplete
        }
        return token
    }
}

public struct APIImportAccess: Sendable {
    public struct Group: Identifiable, Sendable {
        public let id: Int
        public let origin: String
        public let options: [[APISignIn]]
        public let required: Bool
        public fileprivate(set) var requests: [String] = []
        public var option: Int? {
            didSet { if oldValue != option { inputs = [:] } }
        }
        public var inputs: [Int: APIAccessInput] = [:]
        public var methods: [APISignIn] {
            guard let option, options.indices.contains(option) else { return [] }
            return options[option]
        }
    }
    public struct Trust: Sendable {
        public var savedID: UUID?
        public var certificate: Data?
        public init() {}
    }
    public private(set) var origins: [String] = []
    public var groups: [Group] = []
    public var trust: [String: Trust] = [:]
    public var selectedCollections: Set<String>?
    public var selectedEnvironments: Set<UUID>?
    public let collections: [String]
    private let targets: [String: Target]
    private struct Target: Hashable, Sendable {
        let origin: String
        let options: [[APISignIn]]
        let required: Bool
    }

    public init(_ definition: APIDefinition, environmentID: UUID? = nil) {
        selectedEnvironments = environmentID.map { [$0] }
        collections = Set(definition.operations.map(\.group)).sorted()
        var map: [Target: Int] = [:]
        var targets: [String: Target] = [:]
        var seen = Set<String>()
        for op in definition.operations {
            guard let url = URL(string: op.request.url), !op.request.url.contains("{{"),
                let origin = HTTPSOrigin(url: url)?.displayOrigin
            else { continue }
            if seen.insert(origin).inserted { origins.append(origin) }
            let target = Target(
                origin: origin, options: op.signIns, required: op.needsAuthentication)
            targets[op.key] = target
            guard !target.options.isEmpty else { continue }
            let index = map[target] ?? groups.count
            if index == groups.count {
                map[target] = index
                groups.append(
                    Group(
                        id: index, origin: origin, options: op.signIns,
                        required: op.needsAuthentication,
                        option: op.needsAuthentication ? 0 : nil))
            }
            groups[index].requests.append(op.key)
        }
        self.targets = targets
    }

    public func keys(in definition: APIDefinition, origin: String) -> [String] {
        definition.operations.filter {
            targets[$0.key]?.origin == origin && (selectedCollections?.contains($0.group) ?? true)
        }.map(\.key)
    }

    struct Prepared {
        var credentials: [UUID: String] = [:]
        var auth: [String: UUID] = [:]
        var extra: [String: [Field]] = [:]
        var tls: [String: UUID] = [:]
        var summary: [String] = []
    }

    func prepare(_ definition: APIDefinition, workspace: inout Workspace) throws -> Prepared {
        let fresh = APIImportAccess(definition)
        guard fresh.targets == targets, fresh.groups.count == groups.count,
            selectedEnvironments.map({
                !$0.isEmpty && $0.isSubset(of: workspace.environments.map(\.id))
            }) ?? true,
            selectedCollections.map({ !$0.isEmpty && $0.isSubset(of: collections) }) ?? true
        else { throw APIAccessError.stale }
        var result = Prepared()
        let selected = Set(
            definition.operations.filter { selectedCollections?.contains($0.group) ?? true }.map(
                \.key))
        let environment = selectedEnvironments.map { ids in
            workspace.environments.filter { ids.contains($0.id) }.map(\.name).joined(
                separator: ", ")
        }
        func label(_ origin: String, _ purpose: String) -> String {
            ([String(definition.source.title.prefix(48)), purpose, origin, environment].compactMap {
                $0
            }).joined(separator: " · ")
        }
        for (index, group) in groups.enumerated() {
            try Task.checkCancellation()
            let known = fresh.groups[index]
            guard group.requests == known.requests, group.options == known.options,
                group.origin == known.origin
            else { throw APIAccessError.stale }
            let requests = group.requests.filter(selected.contains)
            guard !requests.isEmpty, !group.inputs.values.allSatisfy(\.empty) else { continue }
            guard !group.methods.isEmpty else { throw APIAccessError.incomplete }
            var additional: [Field] = []
            for (position, choice) in group.methods.enumerated() {
                guard let input = group.inputs[position] else { throw APIAccessError.incomplete }
                var method = choice
                if choice.kind == .apiKey && choice.key == nil && input.savedID == nil {
                    guard HTTPEncoding.isHeaderName(input.customKey) else {
                        throw APIAccessError.incomplete
                    }
                    method = APISignIn(
                        name: choice.name, kind: .apiKey, key: input.customKey,
                        location: input.customLocation)
                }
                if let key = method.key, method.location == .header {
                    guard
                        ![
                            "host", "content-length", "connection", "transfer-encoding", "cookie",
                            "set-cookie", "proxy-authorization", "upgrade", "trailer", "te",
                        ].contains(key.lowercased())
                    else { throw APIAccessError.unsafeKey }
                }
                let secretName: String
                if let id = input.savedID {
                    guard position == 0, input.value.isEmpty,
                        let profile = workspace.authProfiles?.first(where: { $0.id == id }),
                        method.matches(profile)
                    else { throw APIAccessError.incompatible }
                    for key in requests { result.auth[key] = id }
                    continue
                } else {
                    let secret = NamedSecret(name: "api-" + UUID().uuidString.lowercased())
                    result.credentials[secret.id] = try input.normalized(for: method)
                    workspace.namedSecrets = (workspace.namedSecrets ?? []) + [secret]
                    secretName = secret.name
                }
                if position == 0 {
                    var profile = AuthenticationProfile()
                    profile.name = label(group.origin, String(method.name.prefix(48)))
                    profile.kind = method.kind
                    profile.username = method.kind == .basic ? input.username : ""
                    profile.secretName = secretName
                    profile.apiKeyName = method.key ?? ""
                    profile.apiKeyLocation = method.location ?? .header
                    workspace.authProfiles = (workspace.authProfiles ?? []) + [profile]
                    for key in requests { result.auth[key] = profile.id }
                } else if let key = method.key, method.location == .header {
                    var field = Field(name: key, value: "{{secret:" + secretName + "}}")
                    field.isMasked = true
                    additional.append(field)
                } else {
                    throw APIAccessError.incompatible
                }
            }
            for key in requests { result.extra[key] = additional }
            let methods = group.methods.map(\.title).joined(separator: " + ")
            result.summary.append("\(methods) · \(requests.count) requests · \(group.origin)")
        }
        for origin in origins {
            guard let choice = trust[origin] else { continue }
            let requests = keys(in: definition, origin: origin)
            guard !requests.isEmpty else { continue }
            let id: UUID
            if let certificate = choice.certificate {
                var tls = TLSProfile()
                tls.mode = .custom
                tls.name = label(origin, "Team CA")
                tls.anchors = [try TLSProfiles.certificateData(certificate)]
                workspace.tlsProfiles = (workspace.tlsProfiles ?? []) + [tls]
                id = tls.id
            } else if let saved = choice.savedID {
                guard let tls = try TLSProfiles.selected(saved, from: workspace.tlsProfiles ?? []),
                    tls.mode != .insecure
                else { throw APIAccessError.incompatible }
                id = saved
            } else {
                continue
            }
            for key in requests { result.tls[key] = id }
            result.summary.append("Certificate · \(requests.count) requests · \(origin)")
        }
        if !result.summary.isEmpty {
            if let selectedCollections {
                result.summary.append(
                    "Collections · " + selectedCollections.sorted().joined(separator: ", "))
            }
            result.summary.append("Environments · " + (environment ?? "Any environment"))
        }
        return result
    }
}

extension RequestDraft {
    public mutating func clearImportedAccess() {
        guard let scope = importedAccess else { return }
        headers.removeAll { field in
            scope.extraHeaders.contains {
                $0.value == field.value && field.value.hasPrefix("{{secret:")
            }
        }
        if let id = scope.authProfileID, authProfileID == id { authProfileID = nil }
        if let id = scope.tlsProfileID, tlsProfileID == id { tlsProfileID = nil }
        importedAccess = nil
    }
}

/// Temporary sign-in for an explicit spec download. Never becomes part of the source snapshot.
public struct APIDocumentSignIn: Sendable {
    public var kind: AuthKind = .none
    public var key = ""
    public var location: APIKeyLocation = .header
    public var input = APIAccessInput()
    public init() {}

    public var method: APISignIn {
        APISignIn(
            name: "Download", kind: kind, key: kind == .apiKey ? key : nil,
            location: kind == .apiKey ? location : nil)
    }

    func apply(to request: inout RequestDraft) throws {
        guard kind != .none, input.savedID == nil else { throw APIAccessError.incomplete }
        if kind == .apiKey {
            guard HTTPEncoding.isHeaderName(key),
                ![
                    "host", "content-length", "connection", "transfer-encoding",
                    "proxy-authorization",
                ].contains(key.lowercased())
            else { throw APIAccessError.unsafeKey }
            request.apiKeyName = key
            request.apiKeyLocation = location
        }
        request.auth = kind
        request.username = kind == .basic ? input.username : ""
        request.credential = try input.normalized(for: method)
    }
}
