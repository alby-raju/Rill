import CryptoKit
import Foundation

public struct APIDefinitionSource: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var location: String
    public var title: String
    public var version: String
    public var snapshot: Data
    public init(id: UUID = UUID(), location: String, title: String, version: String, snapshot: Data)
    {
        self.id = id
        self.location = location
        self.title = title
        self.version = version
        self.snapshot = snapshot
    }
}
public struct APIRequestLink: Codable, Equatable, Sendable {
    public var sourceID: UUID
    public var operationKey: String
    public var baseline: Data
    public var checkContract = true
    public init(sourceID: UUID, operationKey: String, baseline: Data) {
        self.sourceID = sourceID
        self.operationKey = operationKey
        self.baseline = baseline
    }
}
public struct APIOperation: Sendable {
    public let key: String
    public let group: String
    public let operationID: String?
    public let request: RequestDraft
    public enum BodySource: String, Sendable {
        case example, generated, form
    }
    public let bodySource: BodySource?
    public let needsAuthentication: Bool
    public let gaps: [String]
    public internal(set) var parameterIssues: [APIParameterIssue] = []
    public let fingerprint: String
    public internal(set) var signIns: [[APISignIn]] = []
    public internal(set) var servers: [String] = []
    public internal(set) var examples: [String: String] = [:]
    public internal(set) var pathValues: [String: String] = [:]
    public internal(set) var soleResponseCode: Int? = nil
    var original: RequestDraft? = nil

    public func remainingGaps(signedIn: Bool) -> [String] {
        guard signedIn else { return gaps }
        return gaps.filter { gap in
            ![
                "Configure credentials", "Additional security", "Multiple authentication",
                "OAuth/OpenID",
                "Unsupported security scheme", "Cookie API-key auth",
            ].contains(where: gap.hasPrefix)
        }
    }
}
public struct APIDefinition: Sendable {
    public let source: APIDefinitionSource
    public let operations: [APIOperation]
    public let warnings: [String]
    public internal(set) var skipped: [String: HTTPMethod] = [:]
}
public enum APIDefinitionLoader {
    static let sampleNotice =
        "Generated samples are bounded examples, not proof of conformance. Configure credentials and unresolved path/server variables before running. Source snapshots/examples may contain secrets and remain plain text. External references and remote examples are never loaded."
    public static func fetch(_ url: String) async throws -> APIDefinition {
        var request = RequestDraft()
        request.url = url
        let exchange = try await RequestEngine.execute(
            request, environment: nil, budget: ResponseBudget(downloadBytes: 8 * 1024 * 1024))
        guard (200...299).contains(exchange.status) else { throw SchemaError.invalid }
        return try parse(exchange.body, location: url)
    }
    public static func load(_ url: URL) throws -> APIDefinition {
        try parse(
            BoundedFileInput.read(url, limit: 8 * 1024 * 1024), location: url.lastPathComponent)
    }
    public static func parse(_ input: Data, location: String, sourceID: UUID = UUID()) throws
        -> APIDefinition
    {
        guard input.count <= 8 * 1024 * 1024, location.utf8.count <= 4096 else {
            throw SchemaError.limit
        }
        var data = input
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data.removeFirst(3) }
        let root: JSONValue
        if String(decoding: data.prefix(256), as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines
        ).hasPrefix("{") {
            root = try JSONValueParser(data).parse()
        } else {
            let object = try BoundedYAML.object(data, allowAliases: true, exactNumbers: true)
            func rejectMerge(_ value: Any, depth: Int = 0) throws {
                guard depth <= 64 else { throw SchemaError.limit }
                if let object = value as? [String: Any] {
                    guard object["<<"] == nil else { throw SchemaError.unsupported }
                    for child in object.values { try rejectMerge(child, depth: depth + 1) }
                } else if let rows = value as? [Any] {
                    for child in rows { try rejectMerge(child, depth: depth + 1) }
                }
            }
            try rejectMerge(object)
            root = try JSONValueParser(
                JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            ).parse()
        }
        guard let object = root.object, let paths = root["paths"]?.object else {
            throw SchemaError.invalid
        }
        let version = root["openapi"]?.string ?? root["swagger"]?.string ?? ""
        guard
            version == "2.0" || ["3.0.", "3.1.", "3.2."].contains(where: { version.hasPrefix($0) })
        else { throw SchemaError.unsupported }
        let canonical = Data(try ResponseJSON.encoded(root).utf8)
        guard canonical.count <= 8 * 1024 * 1024 else { throw SchemaError.limit }
        let source = APIDefinitionSource(
            id: sourceID, location: location,
            title: root["info"]?["title"]?.string ?? "API definition", version: version,
            snapshot: canonical)
        var generatedBytes = 0
        var operations: [APIOperation] = []
        var skipped = [String: HTTPMethod]()
        var warnings = [Self.sampleNotice]
        func resolve(_ value: JSONValue, depth: Int = 0) throws -> JSONValue {
            guard depth <= 32 else { throw SchemaError.limit }
            if let ref = value["$ref"]?.string {
                return try resolve(root.pointer(ref), depth: depth + 1)
            }
            return value
        }
        let documentURL = URL(string: location).flatMap { url in
            ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
                ? url : nil
        }
        func servers(_ value: JSONValue?) throws -> [String] {
            let declared = value?.array ?? []
            var addresses = [String]()
            if declared.isEmpty {
                let prefix = version == "2.0" ? root["basePath"]?.string ?? "" : ""
                let host = version == "2.0" ? root["host"]?.string : nil
                let schemes =
                    version == "2.0" ? root["schemes"]?.array?.compactMap(\.string) ?? [] : []
                if let host {
                    // Swagger schemes share a host and path. Prefer an explicitly offered
                    // secure transport without synthesizing one for HTTP-only servers.
                    var transports =
                        schemes.isEmpty
                        ? [documentURL?.scheme ?? "https"] : Array(schemes.prefix(20))
                    if transports.first == "http", let secure = transports.firstIndex(of: "https") {
                        transports.swapAt(0, secure)
                    }
                    for scheme in transports {
                        addresses.append(scheme + "://" + host + prefix)
                    }
                } else {
                    addresses.append(prefix.isEmpty ? "/" : prefix)
                }
            }
            for server in declared.prefix(20) {
                guard var address = server["url"]?.string else { throw SchemaError.invalid }
                for (name, variable) in server["variables"]?.object ?? [:] {
                    guard let replacement = variable["default"]?.string else {
                        throw SchemaError.invalid
                    }
                    let token = "{" + name + "}"
                    let occurrences = address.components(separatedBy: token).count - 1
                    guard occurrences * replacement.utf8.count <= 65536 else {
                        throw SchemaError.limit
                    }
                    address = address.replacingOccurrences(of: token, with: replacement)
                    guard address.utf8.count <= 65536 else { throw SchemaError.limit }
                }
                addresses.append(address)
            }
            var choices = [String]()
            for var address in addresses {
                if let url = URL(string: address, relativeTo: documentURL)?.absoluteURL,
                    ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil
                {
                    address = url.absoluteString
                } else if !address.contains("://") && !address.hasPrefix("{{") {
                    address = "{{base_url}}" + (address.hasPrefix("/") ? "" : "/") + address
                }
                if address.hasSuffix("/") { address.removeLast() }
                if !choices.contains(address) { choices.append(address) }
            }
            return choices
        }
        for path in paths.keys.sorted() {
            try Task.checkCancellation()
            guard path.hasPrefix("/"), path.utf8.count <= 4096 else { throw SchemaError.invalid }
            let pathItem = try resolve(paths[path]!)
            guard let item = pathItem.object else { throw SchemaError.invalid }
            if item["query"] != nil || item["additionalOperations"] != nil {
                throw SchemaError.unsupported
            }
            if item["trace"] != nil && warnings.count < 100 {
                warnings.append(
                    "TRACE is unsupported by the native HTTP transport and was omitted: " + path)
            }
            for method in HTTPMethod.allCases {
                guard let operation = item[method.rawValue.lowercased()] else { continue }
                guard operation.object != nil else { throw SchemaError.invalid }
                var request = RequestDraft()
                var gaps: [String] = []
                var bodySource: APIOperation.BodySource?
                request.method = method
                request.name =
                    operation["summary"]?.string ?? operation["operationId"]?.string ?? method
                    .rawValue + " " + path
                let group = operation["tags"]?.array?.first?.string ?? source.title
                let addresses = try servers(
                    operation["servers"] ?? pathItem["servers"] ?? root["servers"])
                guard let address = addresses.first else { throw SchemaError.invalid }
                var examples = [String: String]()
                var pathValues = [String: String]()
                var requestPath = path
                let key = method.rawValue + " " + path
                guard operations.count + skipped.count < 2000 else { throw SchemaError.limit }
                var issues: [APIParameterIssue] = []
                do {
                    let parameters = try APIParameters.merged(path: pathItem, operation: operation)
                    {
                        try resolve($0)
                    }
                    // Swagger form fields share one encoding, even when the file is declared last.
                    let multipart =
                        version == "2.0"
                        && ((operation["consumes"] ?? root["consumes"])?.array?.contains {
                            $0.string?.lowercased() == "multipart/form-data"
                        } == true
                            || parameters.contains {
                                $0["in"]?.string == "formData" && $0["type"]?.string == "file"
                            })
                    for parameter in parameters {
                        try Task.checkCancellation()
                        guard let name = parameter["name"]?.string,
                            let place = parameter["in"]?.string
                        else {
                            throw APIParameterMapping.declaration
                        }
                        let required = parameter["required"]?.bool == true || place == "path"
                        func disable(_ reason: APIParameterIssue.Reason) throws {
                            guard place == "query" || place == "header" else {
                                throw APIParameterMapping.representation
                            }
                            let issue = APIParameterIssue(
                                location: place, name: name, required: required, reason: reason)
                            issues.append(issue)
                            gaps.append(issue.message)
                            var field = Field(name: name)
                            field.enabled = false
                            if place == "header" {
                                request.headers.append(field)
                            } else {
                                request.parameters.append(field)
                            }
                            guard request.headers.count <= 1000, request.parameters.count <= 1000
                            else {
                                throw SchemaError.limit
                            }
                        }
                        let schema: JSONValue
                        do {
                            schema = try resolve(parameter["schema"] ?? parameter)
                        } catch SchemaError.invalid {
                            try disable(.schema)
                            continue
                        }
                        if APIParameterIssue.unsupported(parameter, swagger: version == "2.0") {
                            try disable(.representation)
                            continue
                        }
                        let example = parameter["example"] ?? schema["example"] ?? schema["default"]
                        let sample: JSONValue
                        do {
                            if let example, place == "query" || place == "header" {
                                let rule = APIParameters.rule(for: parameter)
                                if try !JSONSchema.validate(example, schema: rule, root: root)
                                    .findings.isEmpty
                                {
                                    try disable(.example)
                                    continue
                                }
                            }
                            sample = try example ?? APISamples.value(schema, root: root)
                        } catch SchemaError.invalid {
                            try disable(.schema)
                            continue
                        }
                        let text = try APISamples.parameterText(sample)
                        if required && example == nil {
                            gaps.append("Review generated required \(place) parameter: \(name)")
                        }
                        switch place {
                        case "path":
                            pathValues[name] = text
                            let token = "{" + name + "}"
                            let encoded = HTTPEncoding.component(text)
                            guard
                                (requestPath.components(separatedBy: token).count - 1)
                                    * encoded.utf8.count <= 256 * 1024
                            else { throw SchemaError.limit }
                            requestPath = requestPath.replacingOccurrences(of: token, with: encoded)
                            guard requestPath.utf8.count <= 256 * 1024 else {
                                throw SchemaError.limit
                            }
                        case "query":
                            if version == "2.0", let values = sample.array {
                                let parts = try values.map(APISamples.parameterText)
                                switch parameter["collectionFormat"]?.string ?? "csv" {
                                case "multi":
                                    guard parts.count <= 1000 - request.parameters.count else {
                                        throw SchemaError.limit
                                    }
                                    request.parameters.append(
                                        contentsOf: parts.map { Field(name: name, value: $0) })
                                case let format:
                                    let separator =
                                        ["csv": ",", "ssv": " ", "tsv": "\t", "pipes": "|"][format]
                                        ?? ","
                                    request.parameters.append(
                                        Field(name: name, value: parts.joined(separator: separator))
                                    )
                                }
                            } else {
                                request.parameters.append(Field(name: name, value: text))
                            }
                        case "header": request.headers.append(Field(name: name, value: text))
                        case "cookie":
                            gaps.append("Configure required cookie parameter manually: " + name)
                        case "body":
                            bodySource = example == nil ? .generated : .example
                            request.bodyMode = .text
                            request.body = try ResponseJSON.encoded(sample)
                            request.contentType =
                                (operation["consumes"] ?? root["consumes"])?.array?.first?.string
                                ?? "application/json"
                        case "formData":
                            bodySource = .form
                            if multipart {
                                request.bodyMode = .multipart
                                var part = MultipartPart()
                                part.name = name
                                if schema["type"]?.string == "file" {
                                    // Never interpret a spec example as a file on this Mac.
                                    part.kind = .file
                                    part.contentType = "application/octet-stream"
                                    part.enabled = required
                                    gaps.append(
                                        required
                                            ? "Choose a file for \(name) in Body before sending."
                                            : "To include \(name), enable it in Body and choose a file."
                                    )
                                } else {
                                    part.value = text
                                }
                                if request.multipartParts == nil { request.multipartParts = [] }
                                request.multipartParts?.append(part)
                                continue
                            }
                            guard schema["type"]?.string != "file" else {
                                throw SchemaError.unsupported
                            }
                            request.bodyMode = .form
                            if request.formFields == nil { request.formFields = [] }
                            request.formFields?.append(Field(name: name, value: text))
                        default: throw SchemaError.unsupported
                        }
                    }
                    guard !requestPath.contains("{") else { throw APIParameterMapping.path }
                } catch let failure as APIParameterMapping {
                    skipped[key] = method
                    if warnings.count < 100 {
                        warnings.append(
                            "Skipped \(key.prefix(256)). \(failure.remedy) Fix the spec and refresh."
                        )
                    }
                    continue
                }
                request.url = address + requestPath
                if let body = operation["requestBody"] {
                    let body = try resolve(body)
                    guard let content = body["content"]?.object,
                        let media = content.keys.sorted().first(where: {
                            $0 == "application/json" || $0.hasSuffix("+json")
                                || $0.hasPrefix("text/")
                        }), let description = content[media]
                    else { throw SchemaError.unsupported }
                    let schema = try resolve(description["schema"] ?? .object([:]))
                    var example = description["example"]
                    if example == nil, let named = description["examples"]?.object {
                        for name in named.keys.sorted() {
                            try Task.checkCancellation()
                            guard let entry = named[name] else { continue }
                            // Resolve local Example Objects only. Never fetch remote data.
                            if let ref = entry["$ref"]?.string, !ref.hasPrefix("#/") { continue }
                            if let value = try resolve(entry)["value"] {
                                if example == nil { example = value }
                                let rendered =
                                    media.hasPrefix("text/")
                                    ? try ResponseJSON.text(value) : try ResponseJSON.encoded(value)
                                guard rendered.utf8.count <= 1024 * 1024 else {
                                    throw SchemaError.limit
                                }
                                generatedBytes += name.utf8.count + rendered.utf8.count
                                guard generatedBytes <= 16 * 1024 * 1024 else {
                                    throw SchemaError.limit
                                }
                                examples[name] = rendered
                                if examples.count == 20 { break }
                            }
                        }
                    }
                    example = example ?? schema["example"] ?? schema["examples"]?.array?.first
                    bodySource = example == nil ? .generated : .example
                    let sample = try example ?? APISamples.value(schema, root: root)
                    request.bodyMode = .text
                    request.contentType = media
                    request.body =
                        media.hasPrefix("text/")
                        ? try ResponseJSON.text(sample) : try ResponseJSON.encoded(sample)
                }
                let security = operation["security"]?.array ?? root["security"]?.array ?? []
                let needsAuthentication =
                    !security.isEmpty
                    && !security.contains { $0.object?.isEmpty == true }
                let schemes =
                    root["components"]?["securitySchemes"]?.object
                    ?? root["securityDefinitions"]?.object ?? [:]
                let options: [[APISignIn]]
                if operation["security"] == nil && root["security"] == nil {
                    // Leave undeclared access off. An explicit security: [] stays public.
                    options = [
                        [APISignIn(name: "Access token", kind: .bearer)],
                        [APISignIn(name: "Username and password", kind: .basic)],
                        [APISignIn(name: "API key", kind: .apiKey)],
                    ]
                } else {
                    options = try APISignIn.options(security, schemes: schemes) { try resolve($0) }
                }
                for method in options.joined() {
                    generatedBytes += 64 + method.name.utf8.count + (method.key?.utf8.count ?? 0)
                    generatedBytes += method.scopes.reduce(0) { $0 + $1.utf8.count }
                }
                if security.count > 1 {
                    gaps.append(
                        "Multiple authentication options. Choose one when setting up sign-in."
                    )
                }
                if needsAuthentication, let alternative = security.first?.object,
                    !alternative.isEmpty
                {
                    for (index, key) in alternative.keys.sorted().enumerated() {
                        guard let raw = schemes[key] else { throw SchemaError.invalid }
                        let scheme = try resolve(raw)
                        if index > 0 {
                            gaps.append("Additional security scheme needs manual setup: " + key)
                            continue
                        }
                        switch scheme["type"]?.string {
                        case "basic":
                            request.auth = .basic
                            request.username = "{{username}}"
                        case "http" where scheme["scheme"]?.string?.lowercased() == "basic":
                            request.auth = .basic
                            request.username = "{{username}}"
                        case "http" where scheme["scheme"]?.string?.lowercased() == "bearer":
                            request.auth = .bearer
                        case "apiKey":
                            if ["query", "header"].contains(scheme["in"]?.string ?? "") {
                                request.auth = .apiKey
                                request.apiKeyName = scheme["name"]?.string
                                request.apiKeyLocation =
                                    scheme["in"]?.string == "query" ? .query : .header
                            } else {
                                gaps.append("Cookie API-key auth requires manual configuration")
                            }
                        case "oauth2", "openIdConnect":
                            request.auth = .bearer
                            gaps.append(
                                "OAuth/OpenID metadata retained in source; configure native auth/token explicitly"
                            )
                        default:
                            gaps.append("Unsupported security scheme needs manual setup: " + key)
                        }
                        gaps.append("Configure credentials for security scheme: " + key)
                    }
                }
                let responses = operation["responses"]?.object
                let soleCode =
                    responses?.count == 1 ? responses?.keys.first.flatMap { Int($0) } : nil
                if let success = responses?.keys.sorted().first(where: {
                    Int($0).map { (200...299).contains($0) } == true
                }) {
                    request.expectedStatus = success
                } else {
                    gaps.append("No concrete documented success status; review positive test")
                }
                let fingerprint = SHA256.hash(
                    data: Data(
                        try ResponseJSON.encoded(
                            .array([
                                operation, root["components"]?["schemas"] ?? .null,
                                root["definitions"] ?? .null,
                            ])
                        ).utf8)
                ).map { String(format: "%02x", $0) }.joined()
                generatedBytes += addresses.reduce(0) { $0 + $1.utf8.count }
                generatedBytes += pathValues.reduce(0) {
                    $0 + $1.key.utf8.count + $1.value.utf8.count
                }
                generatedBytes +=
                    try JSONEncoder().encode(request).count + group.utf8.count
                    + gaps.reduce(0, { $0 + $1.utf8.count })
                guard generatedBytes <= 16 * 1024 * 1024, request.name.utf8.count <= 4096,
                    group.utf8.count <= 4096, request.url.utf8.count <= 256 * 1024,
                    request.headers.count <= 1000, request.parameters.count <= 1000
                else { throw SchemaError.limit }
                operations.append(
                    APIOperation(
                        key: key, group: group, operationID: operation["operationId"]?.string,
                        request: request, bodySource: bodySource,
                        needsAuthentication: needsAuthentication, gaps: gaps,
                        parameterIssues: issues,
                        fingerprint: fingerprint, signIns: options, servers: addresses,
                        examples: examples,
                        pathValues: pathValues, soleResponseCode: soleCode))
                guard operations.count <= 2000, request.body.utf8.count <= 1024 * 1024 else {
                    throw SchemaError.limit
                }
            }
        }
        if object["webhooks"] != nil || object["callbacks"] != nil {
            warnings.append("Callbacks/webhooks do not generate outgoing requests.")
        }
        return APIDefinition(
            source: source, operations: operations, warnings: warnings, skipped: skipped)
    }
}
enum APISamples {
    static func parameterText(_ value: JSONValue) throws -> String {
        guard case .number = value else { return try ResponseJSON.text(value) }
        let number = try ExactSchemaNumber(value)
        guard abs(number.exponent) + number.digits.count <= 4096 else { throw SchemaError.limit }
        let sign = number.negative ? "-" : ""
        if number.exponent >= 0 {
            return sign + number.digits + String(repeating: "0", count: number.exponent)
        }
        let point = number.digits.count + number.exponent
        if point > 0 {
            let index = number.digits.index(number.digits.startIndex, offsetBy: point)
            return sign + number.digits[..<index] + "." + number.digits[index...]
        }
        return sign + "0." + String(repeating: "0", count: -point) + number.digits
    }
    private struct Budget {
        var nodes = 0
        var bytes = 0
    }
    static func value(_ schema: JSONValue, root: JSONValue, generator: SeededTemplates? = nil)
        throws -> JSONValue
    {
        var budget = Budget()
        return try walk(
            schema, root: root, depth: 0, references: [], generator: generator, budget: &budget)
    }
    private static func literal(_ value: JSONValue, budget: inout Budget) throws -> JSONValue {
        budget.bytes += try ResponseJSON.encoded(value).utf8.count
        guard budget.bytes <= 1024 * 1024 else { throw SchemaError.limit }
        return value
    }
    private static func walk(
        _ schema: JSONValue, root: JSONValue, depth: Int, references: Set<String>,
        generator: SeededTemplates?, budget: inout Budget
    ) throws -> JSONValue {
        try Task.checkCancellation()
        budget.nodes += 1
        guard budget.nodes <= 10_000, budget.bytes <= 1024 * 1024 else { throw SchemaError.limit }
        guard depth <= 16 else { throw SchemaError.limit }
        if let ref = schema["$ref"]?.string {
            guard !references.contains(ref) else { throw SchemaError.unsupported }
            return try walk(
                root.pointer(ref), root: root, depth: depth + 1,
                references: references.union([ref]), generator: generator, budget: &budget)
        }
        if let sample = schema["example"] ?? schema["default"] ?? schema["const"] {
            return try literal(sample, budget: &budget)
        }
        if let choices = schema["enum"]?.array, !choices.isEmpty {
            let index = generator?.integer(in: 0...(choices.count - 1)) ?? 0
            return try literal(choices[index], budget: &budget)
        }
        if let alternatives = schema["oneOf"]?.array ?? schema["anyOf"]?.array {
            guard let first = alternatives.first else { throw SchemaError.invalid }
            return try walk(
                first, root: root, depth: depth + 1, references: references, generator: generator,
                budget: &budget)
        }
        switch schema["type"]?.string {
        case "object", nil:
            var object: [JSONKey: JSONValue] = [:]
            let properties = schema["properties"]?.object ?? [:]
            guard properties.count <= 128 else { throw SchemaError.limit }
            for (name, child) in properties.sorted(by: { $0.key < $1.key }) {
                budget.bytes += name.utf8.count + 6
                object[JSONKey(name)] = try walk(
                    child, root: root, depth: depth + 1, references: references,
                    generator: generator, budget: &budget)
            }
            return .object(object)
        case "array":
            return .array([
                try walk(
                    schema["items"] ?? .object([:]), root: root, depth: depth + 1,
                    references: references, generator: generator, budget: &budget)
            ])
        case "integer":
            if let generator, let range = integerRange(schema) {
                return try literal(.number(String(generator.integer(in: range))), budget: &budget)
            }
            return try literal(schema["minimum"] ?? .number("0"), budget: &budget)
        case "number":
            return try literal(schema["minimum"] ?? .number("0"), budget: &budget)
        case "boolean":
            return try literal(.bool(generator?.integer(in: 0...1) == 1), budget: &budget)
        case "null": return try literal(.null, budget: &budget)
        case "string":
            let sample = generator.map { sampleString(schema, generator: $0) } ?? "example"
            return try literal(.string(Data(sample.utf8)), budget: &budget)
        default: return try literal(.string(Data("example".utf8)), budget: &budget)
        }
    }

    private static func integerRange(_ schema: JSONValue) -> ClosedRange<Int>? {
        guard schema["exclusiveMinimum"] == nil, schema["exclusiveMaximum"] == nil,
            schema["multipleOf"] == nil
        else { return nil }
        if schema["minimum"] == nil, schema["maximum"] == nil { return 0...9999 }
        guard let minimum = schema["minimum"], case .number = minimum,
            let maximum = schema["maximum"], case .number = maximum,
            let lower = (try? parameterText(minimum)).flatMap(Int.init),
            let upper = (try? parameterText(maximum)).flatMap(Int.init), lower <= upper
        else { return nil }
        return lower...upper
    }

    private static func sampleString(_ schema: JSONValue, generator: SeededTemplates) -> String {
        guard schema["minLength"] == nil, schema["maxLength"] == nil, schema["pattern"] == nil
        else { return "example" }
        switch schema["format"]?.string {
        case "uuid": return generator.generate(["$uuid"])
        case "email": return generator.generate(["$email"])
        case nil: return "example-\(generator.integer(in: 0...9999))"
        default: return "example"
        }
    }
}
