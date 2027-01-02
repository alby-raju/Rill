import Foundation

/// An offline comparison, never a receipt for a send. Keep raw examples and response bytes
/// out of the result. A match may be limited to the status if no body schema was declared.
public struct APIOperationTest: Sendable {
    public let operationKey: String
    public let responseID: UUID?
    public let status: Int?
    public let checks: [CheckResult]
    public var passed: Bool { !checks.isEmpty && checks.allSatisfy(\.passed) }
}

extension APIDefinition {
    /// Import only the prepared operations, sharing a single snapshot and preserving
    /// the original IDs used by the assistant. Nothing is written to the user's workspace.
    package func reviewedExamples(_ samples: [APIOperation]) throws -> Workspace {
        guard !samples.isEmpty, Set(samples.map(\.key)).count == samples.count else {
            throw ContractError.requestRejected
        }
        let selected = APIDefinition(source: source, operations: samples, warnings: [])
        let empty = Workspace()
        return try APIImportPlan(selected, current: empty).applying(to: empty)
    }

    /// A one-request import must never act as a refresh: an omitted operation would be seen
    /// as removed. Retain the whole source for local references and give the copy new IDs.
    public func exampleImport(for key: String) throws -> APIDefinition {
        guard let operation = operations.first(where: { $0.key == key }) else {
            throw ContractError.missingSource
        }
        var copy = source
        copy.id = UUID()
        var draft = operation.request
        draft.id = UUID()
        let sample = APIOperation(
            key: key, group: operation.group, operationID: operation.operationID,
            request: draft, bodySource: operation.bodySource,
            needsAuthentication: operation.needsAuthentication, gaps: operation.gaps,
            parameterIssues: operation.parameterIssues,
            fingerprint: operation.fingerprint, signIns: operation.signIns,
            original: operation.original)
        return APIDefinition(
            source: copy, operations: [sample],
            warnings: [
                "Only this request will be created. Rill keeps a separate copy of the full definition. A later refresh will review all its operations."
            ] + warnings)
    }

    /// Use the same documented status, headers and body rules as a linked Workbench request.
    /// A captured response is selected by the user. This does not compare its original URL.
    public func checkOperation(_ key: String, response: Exchange? = nil) throws -> APIOperationTest
    {
        try Task.checkCancellation()
        guard let operation = operations.first(where: { $0.key == key }) else {
            throw ContractError.missingSource
        }
        return try checkOperation(
            operation, root: JSONValueParser(source.snapshot).parse(), response: response)
    }

    func checkOperation(_ operation: APIOperation, root: JSONValue, response: Exchange? = nil)
        throws -> APIOperationTest
    {
        let key = operation.key
        let context = try APIContractContext(root: root, operationKey: key)
        var checks: [CheckResult] = []
        var status: Int?
        if let response {
            guard response.bodyWasTruncated != true else { throw ComparisonError.incomplete }
            status = response.status
            checks = context.responseChecks(response)
        } else {
            var draft = operation.request
            // Never provide credentials or resolve local variables. Check required auth as
            // absent, including Basic auth where the generated username is a placeholder.
            draft.auth = .none
            draft.authProfileID = nil
            draft.tlsProfileID = nil
            var environment = Environment(name: "Example")
            environment.variables = [Field(name: "base_url", value: "https://example.invalid")]
            do {
                var exampleForm: [Field]?
                if draft.bodyMode == .multipart {
                    // Check the generated fields without staging an upload or
                    // opening files. Required file inputs remain unresolved.
                    exampleForm = (draft.multipartParts ?? []).compactMap { part in
                        guard part.enabled, part.kind == .text else { return nil }
                        return Field(name: part.name, value: part.value)
                    }
                    draft.bodyMode = RequestBodyMode.none
                    draft.multipartParts = nil
                } else if draft.bodyMode == .form {
                    exampleForm = draft.formFields
                }
                let request = try RequestEngine.prepare(draft, environment: environment)
                checks = try context.requestChecks(request, exampleForm: exampleForm)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                checks.append(
                    CheckResult(
                        title: "Review the generated URL, parameters, headers and body",
                        passed: false))
            }
            try Task.checkCancellation()
            let scoped = APIDefinition(source: source, operations: [operation], warnings: [])
            if let sample = try DefinitionMocks.routes(scoped, root: root).first {
                status = sample.status
                let response = Exchange(
                    requestID: draft.id, requestName: draft.name, method: draft.method,
                    url: draft.url, status: sample.status, duration: 0, headers: sample.headers,
                    body: Data(sample.body.utf8), checks: [])
                checks += context.responseChecks(response)
            } else {
                checks.append(
                    CheckResult(
                        title: "Document a concrete 2xx response to generate a sample",
                        passed: false))
            }
        }
        try Task.checkCancellation()
        return APIOperationTest(
            operationKey: key, responseID: response?.id, status: status, checks: checks)
    }
}
