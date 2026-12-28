import CoreFoundation
import Foundation

public enum MockResponseFixture {
    public struct NegativeExample: Identifiable, Sendable {
        public let id: UUID
        public let ordinal: Int
        public let path: String
        public let route: MockRoute
    }

    /// Only fixed public keys and Boolean values. No captured response or request URL,
    /// user-defined selector, method, path, headers or auth are copied into the route.
    public static func negativeExamples(for request: RequestDraft) -> [NegativeExample] {
        (request.assertions ?? []).prefix(128).enumerated().compactMap { index, rule in
            guard rule.enabled, rule.kind == .jsonEquals,
                rule.selector.utf8.count <= 32,
                let tokens = try? ResponseJSON.pathTokens(rule.selector),
                tokens.count == 1, let key = tokens.first,
                ["ok", "healthy", "success"].contains(key),
                rule.expected == "true" || rule.expected == "false"
            else { return nil }
            var route = MockRoute()
            route.path = "/check-example"
            let expected = rule.expected == "true"
            func body(_ value: Bool) -> String { "{\"\(key)\":\(value)}" }
            func passes(_ value: Bool) -> Bool {
                let example = ResponseRuleSuggestions.example(
                    for: request, status: route.status, body: body(value))
                return ResponseRules.evaluate([rule], response: example).first?.passed == true
            }
            guard passes(expected), !passes(!expected) else { return nil }
            route.body = body(!expected)
            return NegativeExample(id: rule.id, ordinal: index + 1, path: "$." + key, route: route)
        }
    }

    /// Structural replay template: every scalar value is replaced, rather than guessing secrets.
    /// Object key names remain and require review. Original URLs, headers and payload values do not.
    public static func route(_ response: Exchange, anonymizeKeys: Bool = false) throws -> MockRoute
    {
        guard response.body.count <= 1024 * 1024, response.bodyWasTruncated != true,
            (200...599).contains(response.status)
        else { throw WorkflowError.invalidConfiguration }
        var route = MockRoute()
        route.method = response.method
        route.path = "/recorded-response"
        route.status = response.status
        route.origin = MockFixtureOrigin(kind: .response, sourceID: response.id)
        if (try? JSONValueParser(response.body).parse()) != nil,
            let object = try? JSONSerialization.jsonObject(
                with: response.body, options: .fragmentsAllowed)
        {
            func replace(_ value: Any, depth: Int) throws -> Any {
                guard depth <= 64 else { throw WorkflowError.limit }
                if let dictionary = value as? [String: Any] {
                    if anonymizeKeys {
                        var result: [String: Any] = [:]
                        for (index, key) in dictionary.keys.sorted().enumerated() {
                            result["field\(index+1)"] = try replace(
                                dictionary[key]!, depth: depth + 1)
                        }
                        return result
                    }
                    return try dictionary.mapValues { try replace($0, depth: depth + 1) }
                }
                if let array = value as? [Any] {
                    return try array.map { try replace($0, depth: depth + 1) }
                }
                if value is NSNull { return NSNull() }
                if let number = value as? NSNumber {
                    return CFGetTypeID(number) == CFBooleanGetTypeID() ? false : 0
                }
                return "[REDACTED]"
            }
            route.body = String(
                decoding: try JSONSerialization.data(
                    withJSONObject: replace(object, depth: 0),
                    options: [.fragmentsAllowed, .sortedKeys]), as: UTF8.self)
        } else {
            route.headers = [Field(name: "Content-Type", value: "text/plain")]
            route.body = "[REDACTED RESPONSE]"
        }
        try MockServer.validate([route])
        return route
    }

    /// Import captures as isolated routes. No request target, header, key, cookie or
    /// scalar from a recording becomes a match condition or literal response.
    public static func recording(_ data: Data) throws -> MockProject {
        guard data.count <= 8 * 1024 * 1024,
            let log = try JSONValueParser(data).parse()["log"],
            log["version"]?.string == "1.2",
            let entries = log["entries"]?.array, (1...1000).contains(entries.count)
        else { throw HARImportError.invalid }
        let recordingID = UUID()
        var size = 0
        var routes: [MockRoute] = []
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            guard
                let method = entry["request"]?["method"]?.string.flatMap(
                    HTTPMethod.init(rawValue:)),
                let address = entry["request"]?["url"]?.string,
                let target = URLComponents(string: address),
                ["http", "https"].contains(target.scheme?.lowercased() ?? ""),
                target.host?.isEmpty == false,
                let response = entry["response"], let raw = response["status"],
                let status = try ExactSchemaNumber(raw).nonnegativeInt,
                (200...599).contains(status),
                let content = response["content"]
            else { throw HARImportError.invalid }
            let body: Data
            if let value = content["text"]?.string {
                if let encoding = content["encoding"] {
                    guard encoding.string == "base64", let decoded = Data(base64Encoded: value)
                    else {
                        throw HARImportError.unsupported
                    }
                    body = decoded
                } else {
                    body = Data(value.utf8)
                }
            } else {
                guard content["text"] == nil, content["encoding"] == nil,
                    let rawSize = content["size"],
                    try ExactSchemaNumber(rawSize).nonnegativeInt == 0
                else {
                    throw HARImportError.unsupported
                }
                body = Data()
            }
            if let declared = content["size"] {
                guard try ExactSchemaNumber(declared).nonnegativeInt == body.count else {
                    throw HARImportError.invalid
                }
            }
            let exchange = Exchange(
                requestID: UUID(), requestName: "", method: method, url: "",
                status: status, duration: 0, headers: [], body: body, checks: [])
            var route = try route(exchange, anonymizeKeys: true)
            if body.isEmpty { route.body = "" }
            route.path = "/recordings/\(index+1)"
            route.origin = MockFixtureOrigin(
                kind: .recording, sourceID: recordingID, operation: "/log/entries/\(index)")
            size += route.body.utf8.count
            guard size <= MockRouteFile.maximumBytes else { throw WorkflowError.limit }
            routes.append(route)
        }
        let project = MockProject(name: "Sanitized recording", routes: routes)
        try MockServer.validate(routes)
        _ = try MockProjectFile.encode(project)
        return project
    }
}
