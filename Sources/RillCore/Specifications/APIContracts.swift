import Foundation

public enum ContractError: LocalizedError {
    case missingSource, requestRejected
    public var errorDescription: String? {
        switch self {
        case .missingSource:
            "The linked API definition or operation is missing. Refresh or unlink the request."
        case .requestRejected:
            "The request does not satisfy its supported API contract. Review required parameters, body, credentials and unsupported rules before sending."
        }
    }
}
struct APIContractContext {
    let root: JSONValue
    let path: String
    let method: String
    let pathItem: JSONValue
    let operation: JSONValue
    init?(_ link: APIRequestLink?, definitions: [APIDefinitionSource]) throws {
        guard let link, link.checkContract else { return nil }
        guard let source = definitions.first(where: { $0.id == link.sourceID }) else {
            throw ContractError.missingSource
        }
        try self.init(
            root: JSONValueParser(source.snapshot).parse(), operationKey: link.operationKey)
    }
    init(root: JSONValue, operationKey: String) throws {
        guard let space = operationKey.firstIndex(of: " ") else {
            throw ContractError.missingSource
        }
        self.root = root
        method = String(operationKey[..<space])
        path = String(operationKey[operationKey.index(after: space)...])
        guard let raw = root["paths"]?[path] else { throw ContractError.missingSource }
        func resolved(_ input: JSONValue, root: JSONValue, depth: Int = 0) throws -> JSONValue {
            guard depth <= 32 else { throw SchemaError.limit }
            if let ref = input["$ref"]?.string {
                return try resolved(root.pointer(ref), root: root, depth: depth + 1)
            }
            return input
        }
        pathItem = try resolved(raw, root: root)
        guard let operation = pathItem[method.lowercased()] else {
            throw ContractError.missingSource
        }
        self.operation = operation
    }
    func resolve(_ value: JSONValue, depth: Int = 0) throws -> JSONValue {
        guard depth <= 32 else { throw SchemaError.limit }
        if let ref = value["$ref"]?.string {
            return try resolve(root.pointer(ref), depth: depth + 1)
        }
        return value
    }
    func schema(_ value: JSONValue, against schema: JSONValue) throws -> Bool {
        try JSONSchema.validate(value, schema: schema, root: root).valid
    }
    func scalar(_ text: String, schema: JSONValue) throws -> JSONValue {
        let type = try resolve(schema)["type"]?.string
        if ["integer", "number", "boolean", "null"].contains(type ?? "") {
            return try JSONValueParser(Data(text.utf8)).parse()
        }
        if type == "array" || type == "object" { throw SchemaError.unsupported }
        return .string(Data(text.utf8))
    }
    /// Reviewed collections know the dependencies supplied by login, but not their values.
    /// Ordinary and final dispatch checks always validate every input.
    struct Review {
        let requestID: UUID
        let deferredCookies: Bool
        let deferredAuthorization: Bool
    }

    private func declaredParameters() throws -> [JSONValue] {
        do {
            let parameters = try APIParameters.merged(path: pathItem, operation: operation) {
                try resolve($0)
            }
            // An old link can survive a skipped refresh. A missing path declaration
            // must not turn that operation into a permissive wildcard.
            if path.contains("{") {
                var template = path
                for parameter in parameters where parameter["in"]?.string == "path" {
                    guard let name = parameter["name"]?.string else {
                        throw ContractError.requestRejected
                    }
                    template = template.replacingOccurrences(of: "{" + name + "}", with: "")
                }
                guard !template.contains("{") else { throw ContractError.requestRejected }
            }
            return parameters
        } catch is APIParameterMapping {
            throw ContractError.requestRejected
        }
    }

    static func declaresQuery(
        _ name: String, request: RequestDraft, definitions: [APIDefinitionSource]
    ) throws -> Bool {
        guard let contract = try Self(request.apiLink, definitions: definitions) else {
            return false
        }
        return try contract.declaredParameters().contains {
            $0["in"]?.string == "query" && $0["name"]?.string == name
        }
    }

    func requestChecks(_ request: URLRequest, review: Review? = nil, exampleForm: [Field]? = nil)
        throws -> [CheckResult]
    {
        var checks: [CheckResult] = []
        func check(_ name: String, _ passed: Bool) {
            checks.append(CheckResult(title: "Contract " + name, passed: passed))
        }
        check("method", request.httpMethod == method)
        guard let url = request.url,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { throw ContractError.requestRejected }
        func cookie(_ name: String) -> [String] {
            (request.value(forHTTPHeaderField: "Cookie") ?? "").split(separator: ";")
                .compactMap { field in
                    let pair = field.trimmingCharacters(in: .whitespaces).split(
                        separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    return pair.count == 2 && pair[0] == name ? String(pair[1]) : nil
                }
        }
        let expected = path.split(separator: "/", omittingEmptySubsequences: false)
        let actual = components.percentEncodedPath.split(
            separator: "/", omittingEmptySubsequences: false)
        let suffix = actual.suffix(max(0, expected.count - 1))
        let pathFields = expected.dropFirst()
        check(
            "path",
            suffix.count == pathFields.count
                && zip(pathFields, suffix).allSatisfy { field, value in
                    if field.hasPrefix("{") && field.hasSuffix("}") { return !value.isEmpty }
                    return String(value).removingPercentEncoding
                        == String(field).removingPercentEncoding
                })
        let parameters = try declaredParameters()
        for parameter in parameters {
            guard let name = parameter["name"]?.string, let place = parameter["in"]?.string else {
                throw SchemaError.invalid
            }
            let required = parameter["required"]?.bool == true || place == "path"
            if place == "body" {
                if let body = request.httpBody {
                    check(
                        "request body",
                        try schema(
                            JSONValueParser(body).parse(),
                            against: parameter["schema"] ?? .object([:])))
                } else if required {
                    check("required request body", false)
                }
                continue
            }
            let values: [String]
            switch place {
            case "formData":
                // Only the offline example supplies the original text fields.
                // A wire request still needs its own representation check.
                guard let exampleForm else {
                    check("form representation unsupported", false)
                    continue
                }
                if parameter["type"]?.string == "file" {
                    if required { check("required file missing from offline example", false) }
                    continue
                }
                values = exampleForm.filter { $0.enabled && $0.name == name }.map(\.value)
            case "query":
                values = (components.queryItems ?? []).filter { $0.name == name }.map {
                    $0.value ?? ""
                }
            case "header":
                if review?.deferredAuthorization == true,
                    name.caseInsensitiveCompare("Authorization") == .orderedSame
                {
                    continue
                }
                if review?.deferredCookies == true,
                    name.caseInsensitiveCompare("Cookie") == .orderedSame
                {
                    continue
                }
                values = request.value(forHTTPHeaderField: name).map { [$0] } ?? []
            case "cookie":
                if review?.deferredCookies == true { continue }
                values = cookie(name)
            case "path":
                if let index = pathFields.firstIndex(of: Substring("{" + name + "}")),
                    suffix.count == pathFields.count
                {
                    values = [
                        String(
                            Array(suffix)[
                                pathFields.distance(from: pathFields.startIndex, to: index)]
                        ).removingPercentEncoding ?? ""
                    ]
                } else {
                    values = []
                }
            default: throw SchemaError.unsupported
            }
            if required, let review, place == "query" || place == "path",
                values.isEmpty || (place == "path" && values == [""]),
                MissingReviewedInput.canRequest(name)
            {
                throw MissingReviewedInput(requestID: review.requestID, location: place, name: name)
            }
            if values.isEmpty {
                if required { check("required " + place, false) }
                continue
            }
            let rule = APIParameters.rule(for: parameter)
            if APIParameterIssue.unsupported(parameter, swagger: root["swagger"]?.string == "2.0") {
                check("parameter representation unsupported", false)
                continue
            }
            // Swagger multi encodes one array as repeated query items. Validate
            // the collection as a unit so item and array constraints both apply.
            if root["swagger"]?.string == "2.0", place == "query",
                parameter["collectionFormat"]?.string == "multi",
                rule["type"]?.string == "array", let item = rule["items"]
            {
                guard values.count <= 1000 else { throw SchemaError.limit }
                let array = try values.map { try scalar($0, schema: item) }
                check("query schema", try schema(.array(array), against: rule))
            } else {
                for value in values {
                    check(place + " schema", try schema(scalar(value, schema: rule), against: rule))
                }
            }
        }
        if let raw = operation["requestBody"] {
            let body = try resolve(raw)
            let bytes =
                request.httpBody?.count ?? Int(
                    request.value(forHTTPHeaderField: "Content-Length") ?? "0") ?? 0
            if body["required"]?.bool == true { check("required request body", bytes > 0) }
            if bytes > 0 {
                let type = Self.mediaType(request.value(forHTTPHeaderField: "Content-Type"))
                guard let description = body["content"]?[type] else {
                    check("request media type", false)
                    return checks
                }
                if let rule = description["schema"] {
                    if let data = request.httpBody {
                        let value =
                            type.contains("json")
                            ? try JSONValueParser(data).parse() : .string(data)
                        check("request schema", try schema(value, against: rule))
                    } else {
                        check("streaming body schema unsupported", false)
                    }
                }
            }
        }
        let security = operation["security"]?.array ?? root["security"]?.array ?? []
        if !security.isEmpty {
            let schemes = root["components"]?["securitySchemes"] ?? root["securityDefinitions"]
            let query = components.queryItems ?? []
            var acceptable = false
            for alternative in security {
                guard let entries = alternative.object else { throw SchemaError.invalid }
                var complete = true
                for key in entries.keys {
                    guard let raw = schemes?[key] else { throw SchemaError.invalid }
                    let scheme = try resolve(raw)
                    switch scheme["type"]?.string {
                    case "basic", "http", "oauth2", "openIdConnect":
                        complete =
                            complete
                            && !(request.value(forHTTPHeaderField: "Authorization") ?? "")
                                .trimmingCharacters(in: .whitespaces).isEmpty
                            && !(request.value(forHTTPHeaderField: "Authorization") ?? "")
                                .hasSuffix(" ")
                    case "apiKey":
                        guard let name = scheme["name"]?.string else { throw SchemaError.invalid }
                        if scheme["in"]?.string == "query" {
                            complete =
                                complete
                                && query.contains { $0.name == name && !($0.value ?? "").isEmpty }
                        } else if scheme["in"]?.string == "header" {
                            complete =
                                complete && !(request.value(forHTTPHeaderField: name) ?? "").isEmpty
                        } else if scheme["in"]?.string == "cookie" {
                            complete =
                                complete
                                && (review?.deferredCookies == true
                                    || cookie(name).contains { !$0.isEmpty })
                        } else {
                            complete = false
                        }
                    default: complete = false
                    }
                }
                acceptable = acceptable || complete
            }
            check("security presence (not credential validity)", acceptable)
        }
        return checks
    }
    static func mediaType(_ value: String?) -> String {
        value?.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces)
            .lowercased() ?? ""
    }
    /// Only quote short, declared schema identifiers. Additional properties can be user data.
    private func typeHint(_ finding: SchemaFinding, rule: JSONValue) throws -> String? {
        guard finding.keyword == "type" else { return nil }
        let fields = finding.path.split(separator: "/", omittingEmptySubsequences: false)
            .dropFirst()
        guard fields.count <= 8 else { return nil }
        var current = try resolve(rule)
        var label = ""
        for part in fields {
            if let child = current["properties"]?[String(part)] {
                guard !part.isEmpty, part.utf8.count <= 48,
                    part.allSatisfy({
                        $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")
                    }),
                    !HTTPEncoding.isSensitiveField(String(part))
                else { return nil }
                label += (label.isEmpty ? "" : ".") + part
                current = try resolve(child)
            } else if current["type"]?.string == "array", let child = current["items"],
                let index = Int(part), index >= 0
            {
                label += "[\(index)]"
                current = try resolve(child)
            } else {
                return nil
            }
        }
        guard let type = current["type"]?.string, label.utf8.count <= 120,
            ["object", "array", "string", "integer", "number", "boolean", "null"].contains(type)
        else { return nil }
        return (label.isEmpty ? "body" : label) + " expected " + type
    }

    /// Only the schema walker can produce this detail. Never copy arbitrary check titles into evidence.
    struct TypeMismatch: Encodable, Equatable, Sendable {
        let hint: String
        fileprivate init(_ hint: String) { self.hint = hint }
    }

    func responseChecks(_ response: Exchange, trace: AttemptTrace? = nil) -> [CheckResult] {
        var mismatch: TypeMismatch?
        let checks = evaluateResponse(response, mismatch: &mismatch)
        if let trace {
            // The response body schema, when present, is always the final check.
            for check in checks {
                trace.check(
                    .contract, check.passed,
                    mismatch: check.id == checks.last?.id ? mismatch : nil)
            }
        }
        return checks
    }

    private func evaluateResponse(_ response: Exchange, mismatch: inout TypeMismatch?)
        -> [CheckResult]
    {
        do {
            guard let responses = operation["responses"]?.object else { throw SchemaError.invalid }
            let status = String(response.status)
            guard
                let raw = responses[status] ?? responses[String(status.prefix(1)) + "XX"]
                    ?? responses["default"]
            else {
                return [CheckResult(title: "Contract documented response status", passed: false)]
            }
            let description = try resolve(raw)
            var checks = [CheckResult(title: "Contract documented response status", passed: true)]
            for (name, raw) in description["headers"]?.object ?? [:] {
                let header = try resolve(raw)
                let value = response.headers.first {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                }?.value
                if value == nil && header["required"]?.bool == true {
                    checks.append(
                        CheckResult(title: "Contract required response header", passed: false))
                }
                if let value, let rule = header["schema"] {
                    checks.append(
                        CheckResult(
                            title: "Contract response header schema",
                            passed: try schema(scalar(value, schema: rule), against: rule)))
                }
            }
            let type = Self.mediaType(
                response.headers.first {
                    $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame
                }?.value)
            let rule: JSONValue?
            if let content = description["content"]?.object, !content.isEmpty {
                guard !type.isEmpty,
                    let media = content[type] ?? content[
                        type.split(separator: "/").first.map { String($0) + "/*" } ?? ""]
                        ?? content["*/*"]
                else {
                    checks.append(CheckResult(title: "Contract response media type", passed: false))
                    return checks
                }
                rule = media["schema"]
            } else {
                rule = description["schema"]
            }
            if let rule {
                guard response.bodyWasTruncated != true else { throw SchemaError.invalid }
                let value =
                    type.contains("json")
                    ? try JSONValueParser(response.body).parse() : .string(response.body)
                let validation = try JSONSchema.validate(value, schema: rule, root: root)
                var title = "Contract response schema"
                if !validation.unsupported.isEmpty {
                    title += " · unsupported rules"
                } else if let finding = validation.findings.first(where: { $0.keyword == "type" }),
                    let hint = try? typeHint(finding, rule: rule)
                {
                    title += " · " + hint
                    mismatch = TypeMismatch(hint)
                }
                checks.append(CheckResult(title: title, passed: validation.valid))
            }
            return checks
        } catch {
            return [CheckResult(title: "Contract response invalid or unsupported", passed: false)]
        }
    }
}
