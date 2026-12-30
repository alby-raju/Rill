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
            request: draft, gaps: operation.gaps, fingerprint: operation.fingerprint)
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
        let context = try APIContractContext(
            root: JSONValueParser(source.snapshot).parse(), operationKey: key)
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
            var environment = Environment(name: "Example")
            environment.variables = [Field(name: "base_url", value: "https://example.invalid")]
            do {
                let request = try RequestEngine.prepare(draft, environment: environment)
                checks = try context.requestChecks(request)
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
            if let sample = try DefinitionMocks.routes(scoped).first {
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
