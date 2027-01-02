import Foundation

public enum APIImportProblem: LocalizedError {
    case noUsableOperations

    public var errorDescription: String? {
        "No requests could be imported. Correct the parameter declarations and choose the source again."
    }
}

/// Findings carry no example data. The operation owns the key and the original
/// declaration stays in the source snapshot for contract checks and refresh.
public struct APIParameterIssue: Sendable {
    public enum Reason: Sendable { case representation, example, schema }
    public let location: String
    public let name: String
    public let required: Bool
    public let reason: Reason

    var message: String {
        let subject = "\(location) parameter “\(name.prefix(96))”"
        let problem: String
        switch reason {
        case .representation: problem = "uses an unsupported format"
        case .example: problem = "has an invalid example"
        case .schema: problem = "has an unresolved schema"
        }
        let fix =
            reason == .example ? "Edit the value before enabling it." : "Fix the spec and refresh."
        return (required ? "Needs setup" : "Warning")
            + " · The \(subject) \(problem). It starts disabled. " + fix
    }

    static func unsupported(_ parameter: JSONValue, swagger: Bool) -> Bool {
        if parameter["content"] != nil { return true }
        if let style = parameter["style"], !["simple", "form"].contains(style.string ?? "") {
            return true
        }
        if swagger, let format = parameter["collectionFormat"] {
            return !["multi", "csv", "ssv", "tsv", "pipes"].contains(format.string ?? "")
        }
        return false
    }
}

extension APIOperation {
    /// Warnings remain visible during review. An optional parameter omitted
    /// from the generated request needs no input to preview that request.
    package func requiredSetup(signedIn: Bool) -> [String] {
        let omitted = Set(parameterIssues.lazy.filter { !$0.required }.map(\.message))
        return remainingGaps(signedIn: signedIn).filter { !omitted.contains($0) }
    }
}

public struct APIImportSummary: Sendable, Encodable {
    public let ready: Int
    public let warnings: Int
    public let needsSetup: Int
    public let skipped: Int
}

extension APIDefinition {
    public var summary: APIImportSummary {
        var warnings = 0
        var setup = 0
        for op in operations {
            if op.parameterIssues.contains(where: \.required)
                || op.gaps.count > op.parameterIssues.count
            {
                setup += 1
            } else if !op.parameterIssues.isEmpty {
                warnings += 1
            }
        }
        return APIImportSummary(
            ready: operations.count - warnings - setup, warnings: warnings,
            needsSetup: setup, skipped: skipped.count)
    }
}

/// Only known, local mapping problems can omit an operation. Unrelated parser,
/// security, cancellation and resource errors still propagate to the caller.
enum APIParameterMapping: Error {
    case declaration, path, representation, reference

    var remedy: String {
        switch self {
        case .declaration: "Check the parameter name, location and required flag."
        case .path: "Check the path placeholders and their parameter declarations."
        case .representation: "Correct the parameter format."
        case .reference: "Repair the missing local parameter reference."
        }
    }
}

enum APIParameters {
    static func rule(for parameter: JSONValue) -> JSONValue {
        return
            parameter["schema"]
            ?? .object(
                Dictionary(
                    uniqueKeysWithValues: (parameter.object ?? [:]).filter {
                        JSONSchema.supported.contains($0.key)
                            && !["required", "example"].contains($0.key)
                    }.map { (JSONKey($0.key), $0.value) }))
    }

    private struct Key: Hashable {
        let name: String
        let location: String
    }

    /// Operation declarations override inherited ones. Deduplicate once in
    /// reverse order to preserve last-declaration order without quadratic scans.
    static func merged(
        path: JSONValue, operation: JSONValue, resolve: (JSONValue) throws -> JSONValue
    ) throws -> [JSONValue] {
        var result: [JSONValue] = []
        var seen = Set<Key>()
        for owner in [operation, path] {
            guard let raw = owner["parameters"] else { continue }
            guard let declarations = raw.array else { throw APIParameterMapping.declaration }
            for declaration in declarations.reversed() {
                try Task.checkCancellation()
                let parameter: JSONValue
                do { parameter = try resolve(declaration) } catch SchemaError.invalid {
                    throw APIParameterMapping.reference
                }
                guard let name = parameter["name"]?.string,
                    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    let location = parameter["in"]?.string,
                    ["path", "query", "header", "cookie", "formData", "body"].contains(location)
                else { throw APIParameterMapping.declaration }
                guard seen.insert(Key(name: name, location: location)).inserted else { continue }
                guard parameter["required"] == nil || parameter["required"]?.bool != nil else {
                    throw APIParameterMapping.declaration
                }
                result.append(parameter)
            }
        }
        return result.reversed()
    }
}
