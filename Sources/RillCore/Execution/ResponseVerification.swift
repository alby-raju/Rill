import Foundation

/// Session-only. No response, header or capture value goes into the verification result.
public enum ResponseVerificationError: String, LocalizedError, Sendable {
    case incomplete = "Use complete HTTP examples for this request, each up to 64 KiB."
    case unsupported =
        "Verify plain HTTP rules here. Use the runner for hooks, GraphQL and contracts."
    case invalidRule =
        "Check the status, header, JSON selector and expected value. JSON existence alone is unsupported."
    case missing = "A required field is unavailable. Check the path and both complete examples."
    case duplicateCapture = "This variable already has a capture. Review it in Workflow."
    case duplicate = "This check is already configured. Review it in Workflow."
    case positive = "The passing example fails an existing check or the proposed rule."
    case negative =
        "The proposed check also passes the failing example. Choose a more specific rule."
    case stale = "The request changed. Compare the examples again before applying."
    case capture = "A capture is missing, ambiguous or invalid on the passing example."
    public var errorDescription: String? { rawValue }
}

public struct VerifiedResponseCheck: Sendable {
    public let rule: ResponseAssertion
    public let addedStatus: Int?
    public let validatedCaptures: Int
    private let original: RequestDraft

    fileprivate init(_ rule: ResponseAssertion, status: Int?, draft: RequestDraft, captures: Int) {
        self.rule = rule
        addedStatus = status
        original = draft
        validatedCaptures = captures
    }

    /// Never overwrite a concurrent draft or silently add the rule twice.
    public func applying(to draft: RequestDraft) throws -> RequestDraft {
        guard original == draft else { throw ResponseVerificationError.stale }
        var result = draft
        if let addedStatus { result.expectedStatus = String(addedStatus) }
        result.assertions = (draft.assertions ?? []) + [rule]
        return result
    }
}

extension ResponseRuleSuggestions {
    /// Local, user-entered example. Keep these inputs out of workspace and history.
    public static func example(
        for draft: RequestDraft, status: Int, body: String, headers: [Field] = []
    ) -> Exchange {
        Exchange(
            requestID: draft.id, requestName: "", method: draft.method, url: "", status: status,
            duration: 0, headers: headers, body: Data(body.utf8), checks: [])
    }

    public static func verify(
        _ candidate: ResponseAssertion, for draft: RequestDraft, passing: Exchange,
        failing: Exchange
    ) throws -> VerifiedResponseCheck {
        try Task.checkCancellation()
        guard draft.graphql == nil, draft.apiLink?.checkContract != true,
            draft.preHook?.enabled != true, draft.postHook?.enabled != true
        else { throw ResponseVerificationError.unsupported }
        let assertions = draft.assertions ?? []
        let captures = (draft.extractions ?? []).filter(\.enabled)
        try ResponseRules.validate(assertions + [candidate], captures)
        try validate(passing, for: draft)
        try validate(failing, for: draft)
        guard candidate.enabled, candidate.expected.utf8.count <= 4096 else {
            throw ResponseVerificationError.invalidRule
        }
        switch candidate.kind {
        case .status:
            guard Int(candidate.expected).map({ (100...599).contains($0) }) == true else {
                throw ResponseVerificationError.invalidRule
            }
        case .headerExists, .headerContains:
            guard HTTPEncoding.isHeaderName(candidate.selector),
                candidate.kind == .headerExists || !candidate.expected.isEmpty
            else { throw ResponseVerificationError.invalidRule }
            for example in [passing, failing] {
                let fields = example.headers.filter {
                    $0.name.caseInsensitiveCompare(candidate.selector) == .orderedSame
                }
                guard
                    candidate.kind == .headerExists
                        || (!fields.isEmpty
                            && fields.allSatisfy {
                                $0.isMasked != true
                            })
                else { throw ResponseVerificationError.missing }
            }
        case .bodyContains:
            guard !candidate.expected.isEmpty, String(data: passing.body, encoding: .utf8) != nil,
                String(data: failing.body, encoding: .utf8) != nil
            else { throw ResponseVerificationError.invalidRule }
        case .jsonEquals:
            guard (try? ResponseJSON.pathTokens(candidate.selector)) != nil,
                (try? ResponseJSON.parse(Data(candidate.expected.utf8))) != nil
            else { throw ResponseVerificationError.invalidRule }
            for example in [passing, failing] {
                guard (try? ResponseJSON.value(example.body, path: candidate.selector)) != nil
                else {
                    throw ResponseVerificationError.missing
                }
            }
        }
        let enabled = assertions.filter(\.enabled)
        guard !enabled.contains(where: { equivalent($0, candidate) }),
            !(candidate.kind == .status && Int(draft.expectedStatus) == Int(candidate.expected)),
            !(candidate.kind == .bodyContains && draft.bodyContains == candidate.expected)
        else { throw ResponseVerificationError.duplicate }
        let unchecked =
            enabled.isEmpty && draft.bodyContains.isEmpty && draft.expectedStatus.isEmpty
        // File runs default to 2xx only while unchecked. Explicitly review a narrower
        // exact status when adding the first non-status assertion to a v1 document.
        let addStatus = unchecked && candidate.kind != .status
        guard !unchecked || (200...299).contains(passing.status),
            draft.expectedStatus.isEmpty || Int(draft.expectedStatus) == passing.status,
            draft.bodyContains.isEmpty
                || String(data: passing.body, encoding: .utf8)?.contains(
                    draft.bodyContains) == true,
            ResponseRules.evaluate(enabled + [candidate], response: passing).allSatisfy(\.passed)
        else { throw ResponseVerificationError.positive }
        guard ResponseRules.evaluate([candidate], response: failing).first?.passed == false else {
            throw ResponseVerificationError.negative
        }
        try Task.checkCancellation()
        guard (try? ResponseRules.extract(captures, response: passing)) != nil else {
            throw ResponseVerificationError.capture
        }
        return VerifiedResponseCheck(
            candidate, status: addStatus ? passing.status : nil, draft: draft,
            captures: captures.count)
    }

    private static func equivalent(_ a: ResponseAssertion, _ b: ResponseAssertion) -> Bool {
        guard a.kind == b.kind else { return false }
        switch a.kind {
        case .status: return Int(a.expected) == Int(b.expected)
        case .bodyContains: return a.expected == b.expected
        case .headerExists, .headerContains:
            return a.selector.caseInsensitiveCompare(b.selector) == .orderedSame
                && (a.kind == .headerExists || a.expected == b.expected)
        case .jsonEquals:
            return (try? ResponseJSON.pathTokens(a.selector))
                == (try? ResponseJSON.pathTokens(b.selector))
                && (try? ResponseJSON.parse(Data(a.expected.utf8)))
                    == (try? ResponseJSON.parse(Data(b.expected.utf8)))
        }
    }

    private static func validate(_ example: Exchange, for draft: RequestDraft) throws {
        guard example.requestID == draft.id, example.method == draft.method,
            example.bodyWasTruncated != true, !example.previewIsTruncated,
            example.originalBodyBytes == nil || example.originalBodyBytes == example.body.count,
            (100...599).contains(example.status), example.headers.count <= 128,
            example.headers.reduce(
                example.body.count,
                {
                    $0 + $1.name.utf8.count + $1.value.utf8.count
                }) <= 64 * 1024
        else { throw ResponseVerificationError.incomplete }
    }

    public static func verifyCapture(
        _ candidate: ResponseExtraction, for draft: RequestDraft, example: Exchange
    ) throws -> VerifiedResponseCapture {
        try Task.checkCancellation()
        try validate(example, for: draft)
        let existing = draft.extractions ?? []
        guard !existing.contains(where: { $0.variable == candidate.variable }) else {
            throw ResponseVerificationError.duplicateCapture
        }
        guard candidate.enabled,
            (try? ResponseRules.extract(existing + [candidate], response: example)) != nil
        else {
            throw ResponseVerificationError.capture
        }
        return VerifiedResponseCapture(original: draft, capture: candidate)
    }
}

public struct VerifiedResponseCapture: Sendable {
    fileprivate let original: RequestDraft
    public let capture: ResponseExtraction

    public func applying(to draft: RequestDraft) throws -> RequestDraft {
        guard draft == original else { throw ResponseVerificationError.stale }
        var result = draft
        result.extractions = (draft.extractions ?? []) + [capture]
        return result
    }
}
