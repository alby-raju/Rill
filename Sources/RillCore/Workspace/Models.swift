import Foundation

public struct Field: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var enabled = true
    public var name: String
    public var value: String
    public var fileTextName: String?
    public var isMasked: Bool?
    public init(name: String = "", value: String = "") {
        self.name = name
        self.value = value
    }
}
/// Methods use HTTP token syntax. Codable keeps the original single-string wire format.
public struct HTTPMethod: RawRepresentable, Codable, CaseIterable, Hashable, Sendable {
    public let rawValue: String
    public init?(rawValue: String) {
        guard rawValue.utf8.count <= 64, HTTPEncoding.isHeaderName(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    public static let GET = Self(rawValue: "GET")!
    public static let POST = Self(rawValue: "POST")!
    public static let PUT = Self(rawValue: "PUT")!
    public static let PATCH = Self(rawValue: "PATCH")!
    public static let DELETE = Self(rawValue: "DELETE")!
    public static let HEAD = Self(rawValue: "HEAD")!
    public static let OPTIONS = Self(rawValue: "OPTIONS")!
    /// Standard operations used for discovery in API definitions.
    public static let allCases: [Self] = [.GET, .POST, .PUT, .PATCH, .DELETE, .HEAD, .OPTIONS]
}
public enum AuthKind: String, Codable, CaseIterable, Sendable {
    case none = "None", bearer = "Bearer token", basic = "Basic", apiKey = "API key"
}
public enum APIKeyLocation: String, Codable, CaseIterable, Sendable {
    case header = "Header", query = "Query"
}
public enum RequestBodyMode: String, Codable, CaseIterable, Sendable {
    case none = "None", text = "Raw text", form = "Form fields", multipart = "Multipart", binary =
        "Binary file"
}
public struct RequestPreview: Sendable {
    public var summary: PreparedRequestSummary
    public var deferredSecrets: Bool
    public var deferredUpload: Bool
}
public struct PreparedRequestSummary: Codable, Equatable, Sendable {
    public var method: String
    public var url: String
    public var headers: [Field]
    public var bodyBytes: Int?
    public var tlsPolicy: String?
    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try WorkspaceFile.atomicWrite(encoder.encode(self), to: url)
    }
    public init(_ request: URLRequest) {
        method = request.httpMethod ?? "GET"
        var components = request.url.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)
        }
        if let items = components?.queryItems {
            components?.queryItems = items.map { URLQueryItem(name: $0.name, value: "[redacted]") }
        }
        components?.fragment = nil
        url = components?.url?.absoluteString ?? "Unavailable"
        let visible: Set<String> = ["accept", "content-type", "user-agent", "content-length"]
        headers = (request.allHTTPHeaderFields ?? [:]).map {
            Field(
                name: $0.key, value: visible.contains($0.key.lowercased()) ? $0.value : "[redacted]"
            )
        }.sorted { $0.name < $1.name }
        bodyBytes =
            request.httpBody?.count
            ?? request.value(forHTTPHeaderField: "Content-Length").flatMap(Int.init)
    }
}
public struct RequestDraft: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var collectionID: UUID?
    public var name = "Untitled request"
    public var method: HTTPMethod = .GET
    public var url = ""
    public var headers: [Field] = []
    public var parameters: [Field] = []
    public var pathParameters: [Field]?
    public var body = ""
    public var hasTextAlternative: Bool?
    public var contentType = "application/json"
    public var bodyMode: RequestBodyMode?
    public var formFields: [Field]?
    public var multipartParts: [MultipartPart]?
    public var binaryFile: UploadFileReference?
    public var binaryContentType: String?
    public var apiKeyName: String?
    public var apiKeyLocation: APIKeyLocation?
    public var tlsProfileID: UUID?
    public var authProfileID: UUID?
    public var inheritsCollectionAuth: Bool?
    public var auth: AuthKind = .none
    public var username = ""
    public var credential = ""
    public var timeout: Double = 30
    public var foreignScripts: [ForeignScriptSource]?
    public var assertions: [ResponseAssertion]?
    public var extractions: [ResponseExtraction]?
    public var graphql: GraphQLConfiguration?
    public var inactiveGraphQL: GraphQLConfiguration?
    public var apiLink: APIRequestLink?
    public var importedAccess: APIAccessScope?
    public var preHook: RequestHook?
    public var postHook: RequestHook?
    public var expectedStatus = ""
    public var bodyContains = ""
    public init(collectionID: UUID? = nil) { self.collectionID = collectionID }

    /// Create an independent test without capturing a response body, cookie or header value.
    public func testCopy(from response: Exchange) throws -> RequestDraft {
        guard response.requestID == id, (100...599).contains(response.status) else {
            throw WorkflowError.invalidConfiguration
        }
        var copy = self
        copy.id = UUID()
        copy.name = String(name.prefix(180)) + " · HTTP \(response.status)"
        copy.expectedStatus = String(response.status)
        copy.assertions = assertions?.filter { $0.kind != .status }
        return copy
    }
}
public struct RequestCollection: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var icon: WorkspaceIcon?
    public var authProfileID: UUID?
    public init(name: String) { self.name = name }
}
public struct Environment: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var parentID: UUID?
    /// The materialized parent remains the only lookup path, including for older clients.
    /// Absent on legacy documents, where a link to the default followed its replacement.
    var followsWorkspaceDefault: Bool?
    public var isDefault: Bool?
    public var isLocalOnly: Bool?
    public var color: String?
    public var name: String
    public var variables: [Field] = []
    public init(name: String) { self.name = name }
}
public struct CheckResult: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var title: String
    public var passed: Bool
    public init(title: String, passed: Bool) {
        self.title = title
        self.passed = passed
    }
}
public struct ExecutionEvent: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var elapsed: Double
    public var title: String
    public init(elapsed: Double, title: String) {
        self.elapsed = elapsed
        self.title = title
    }
}
public struct Exchange: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var date = Date()
    public var requestID: UUID
    public var requestName: String
    public var method: HTTPMethod
    public var url: String
    public var status: Int
    public var duration: Double
    public var headers: [Field]
    public var body: Data
    public var checks: [CheckResult]
    public var preparedRequest: PreparedRequestSummary?
    public var previewLimit: Int?
    public var downloadLimit: Int?
    public var originalBodyBytes: Int?
    public var bodyWasTruncated: Bool?
    public var events: [ExecutionEvent]?
    /// Never persisted in history, workspace files, backups or exports.
    var evidenceBox: EvidenceBox? = nil
    public internal(set) var evidence: AttemptEvidence? {
        get { evidenceBox?.value }
        set { evidenceBox = newValue.map(EvidenceBox.init) }
    }
    private enum CodingKeys: String, CodingKey {
        case id, date, requestID, requestName, method, url, status, duration, headers, body, checks
        case preparedRequest, previewLimit, downloadLimit, originalBodyBytes, bodyWasTruncated,
            events
    }
    public var previewByteLimit: Int {
        min(max(previewLimit ?? ResourceLimits.previewBytes, 128), 8 * 1024 * 1024)
    }
    public var text: String {
        String(data: body, encoding: .utf8)
            ?? "Binary response (\(body.count) bytes). Export to inspect."
    }
    public var previewIsTruncated: Bool { body.count > previewByteLimit }
    public func previewText(pretty: Bool) -> String {
        if previewIsTruncated || bodyWasTruncated == true {
            let prefix = body.prefix(previewByteLimit)
            if pretty, ResponseInspection.kind(self) == .json,
                let formatted = try? JSONTextFormatter.previewPrefix(prefix)
            {
                return formatted
            }
            return String(decoding: prefix, as: UTF8.self)
        }
        return pretty ? prettyText : text
    }
    public var prettyText: String {
        guard body.count <= previewByteLimit, bodyWasTruncated != true else {
            return previewText(pretty: false)
        }
        guard let raw = String(data: body, encoding: .utf8),
            let formatted = try? JSONTextFormatter.pretty(raw)
        else { return text }
        return formatted
    }
}
public struct Workspace: Codable, Equatable, Sendable {
    public var version = 1
    public var name: String?
    public var icon: WorkspaceIcon?
    public var storageRevision: UUID?
    public var collections: [RequestCollection] = []
    public var requests: [RequestDraft] = []
    public var environments: [Environment] = []
    public var apiDefinitions: [APIDefinitionSource]?
    public var mockProjects: [MockProject]?
    public var authProfiles: [AuthenticationProfile]?
    public var namedSecrets: [NamedSecret]?
    public var tlsProfiles: [TLSProfile]?
    public var selectedEnvironmentID: UUID?
    public var history: [Exchange] = []
    public init() {}
    /// Session history and the internal storage token are not user edits.
    /// Credentials still count because they must be saved in the companion store.
    public func needsSave(comparedTo previous: Workspace) -> Bool {
        var current = self
        var earlier = previous
        current.history = []
        earlier.history = []
        current.storageRevision = nil
        earlier.storageRevision = nil
        return current != earlier
    }
    public static var starter: Workspace {
        var workspace = Workspace()
        let collection = RequestCollection(name: "My first collection")
        workspace.collections = [collection]
        var request = RequestDraft(collectionID: collection.id)
        request.name = "New request"
        workspace.requests = [request]
        return workspace
    }
}
