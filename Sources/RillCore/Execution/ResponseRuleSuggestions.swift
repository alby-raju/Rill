import Foundation

/// Proposed rules only. Accepting one is an explicit edit to an autosaved request.
public struct ResponseRuleSuggestions: Sendable {
    public let assertion: ResponseAssertion?
    public let extraction: ResponseExtraction?

    public init(response: Exchange?) {
        guard let response, (100...599).contains(response.status) else {
            assertion = nil
            extraction = nil
            return
        }

        var check = ResponseAssertion()
        var capture = ResponseExtraction()

        // Keep previews cheap and never copy arbitrary keys or strings into a saved rule.
        if response.bodyWasTruncated != true, !response.previewIsTruncated,
            response.body.count <= 16 * 1024,
            case .object(let object)? = try? ResponseJSON.parse(response.body)
        {
            for (key, variable) in [
                ("ok", "isHealthy"), ("healthy", "isHealthy"), ("success", "isSuccessful"),
            ] {
                guard case .bool(let value)? = object[JSONKey(key)] else { continue }
                check.kind = .jsonEquals
                check.selector = "$.\(key)"
                check.expected = String(value)
                capture.kind = .json
                capture.selector = check.selector
                capture.variable = variable
                assertion = check
                extraction = capture
                return
            }
        }

        check.kind = .status
        check.expected = String(response.status)
        assertion = check

        // Header extraction requires exactly one matching field. Only save its name.
        let contentTypes = response.headers.filter {
            $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame
        }
        guard contentTypes.count == 1, let field = contentTypes.first,
            field.isMasked != true, !field.value.isEmpty, field.value.utf8.count <= 1024 * 1024
        else {
            extraction = nil
            return
        }
        capture.kind = .header
        capture.selector = "Content-Type"
        capture.variable = "contentType"
        extraction = capture
    }
}
