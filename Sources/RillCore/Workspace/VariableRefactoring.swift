import Foundation

public enum VariableEditError: LocalizedError {
    case conflict, invalid, missing, hook, masked, joined
    public var errorDescription: String? {
        switch self {
        case .joined: "This edit would change another template. Separate the references first."
        case .masked: "A masked variable cannot be written into a draft as plain text."
        case .invalid:
            "Choose a different variable name using letters, digits, _, . or -. Request and response namespaces are reserved."
        case .conflict: "That name is already used. No definitions or references changed."
        case .missing: "No matching active reference was found."
        case .hook: "A native hook cannot be safely edited. Repair its JSON and try again."
        }
    }
}

/// A transaction operates on value copies. Saved requests and dirty drafts stay distinct.
/// Never rewrite historical exchanges, schema snapshots, uploaded files or foreign scripts.
public struct VariableRefactoring: Sendable {
    public let workspace: Workspace
    public let editor: EditorSessionState
    public let definitions: Int
    public let references: Int

    public static func rename(
        _ old: String, to new: String, in workspace: Workspace,
        editor: EditorSessionState
    ) throws -> Self {
        guard old != new, !old.isEmpty, !old.hasPrefix("secret:"), !old.hasPrefix("$"),
            ResponseRules.validVariable(new), !new.hasPrefix("request."),
            !new.hasPrefix("response.")
        else { throw VariableEditError.invalid }
        let pass = VariableEdit(name: old, action: .rename(new))
        var saved = workspace
        var pending = editor
        for i in saved.environments.indices {
            for j in saved.environments[i].variables.indices {
                try pass.definition(&saved.environments[i].variables[j].name)
                try pass.field(&saved.environments[i].variables[j].value, "Environment")
            }
        }
        guard pass.definitions > 0 else { throw VariableEditError.missing }
        if var profiles = saved.authProfiles {
            for i in profiles.indices {
                if var variable = profiles[i].credentialVariable {
                    try pass.definition(&variable)
                    profiles[i].credentialVariable = variable
                }
                try pass.field(&profiles[i].username, "Profile username")
                try pass.field(&profiles[i].apiKeyName, "Profile API key name")
            }
            saved.authProfiles = profiles
        }
        for i in saved.requests.indices { try pass.request(&saved.requests[i]) }
        for i in pending.drafts.indices { try pass.request(&pending.drafts[i]) }
        var storage = saved
        storage.history = []
        _ = try WorkspaceFile.encode(storage)
        try pending.validate(in: saved)
        return Self(
            workspace: saved, editor: pending, definitions: pass.definitions,
            references: pass.references)
    }

    /// Reuse the editor's escaping and field order. These are potential uses only.
    static func dependencies(in draft: RequestDraft) throws -> Set<String> {
        var copy = draft
        copy.headers.removeAll { !$0.enabled }
        copy.parameters.removeAll { !$0.enabled }
        copy.pathParameters?.removeAll { !$0.enabled }
        copy.formFields?.removeAll { !$0.enabled }
        copy.inactiveGraphQL = nil
        copy.preHook = nil
        copy.postHook = nil
        if copy.graphql != nil || (copy.bodyMode != nil && copy.bodyMode != .text) {
            copy.body = ""
        }
        if copy.bodyMode != .form { copy.formFields = nil }
        if copy.bodyMode != .multipart { copy.multipartParts = nil }
        if copy.auth == .none { copy.credential = "" }
        if copy.auth != .basic { copy.username = "" }
        if copy.auth != .apiKey { copy.apiKeyName = nil }
        let pass = VariableEdit(name: "", action: .dependencies)
        try pass.request(&copy)
        return pass.dependencies
    }

    static func dependencies(in text: String) throws -> Set<String> {
        var copy = text
        let pass = VariableEdit(name: "", action: .dependencies)
        try pass.field(&copy, "")
        return pass.dependencies
    }

    /// Reference positions are local to an immutable request snapshot, in editor field order.
    public static func locations(_ name: String, in draft: RequestDraft) throws -> [String] {
        var copy = draft
        let pass = VariableEdit(name: name, action: .locate)
        try pass.request(&copy)
        return pass.locations
    }

    public static func replace(
        _ name: String, occurrence: Int, in draft: RequestDraft,
        environment: Environment?, escape: Bool
    ) throws -> RequestDraft {
        guard occurrence >= 0, !name.hasPrefix("secret:"), !name.hasPrefix("$")
        else { throw VariableEditError.invalid }
        var copy = draft
        let pass = VariableEdit(name: name, action: .replace(occurrence, environment, escape))
        try pass.request(&copy)
        guard occurrence < pass.references else { throw VariableEditError.missing }
        if let config = copy.graphql { try GraphQL.validateStorage(config) }
        if let config = copy.inactiveGraphQL { try GraphQL.validateStorage(config) }
        return copy
    }
}

private final class VariableEdit {
    enum Action {
        case rename(String), locate, dependencies, replace(Int, Environment?, Bool)
    }
    let name: String
    let action: Action
    var definitions = 0
    var references = 0
    var locations = [String]()
    var dependencies = Set<String>()
    private var remaining = ResourceLimits.workspaceBytes
    init(name: String, action: Action) {
        self.name = name
        self.action = action
    }

    func definition(_ text: inout String) throws {
        guard case .rename(let new) = action else { return }
        guard text != new else { throw VariableEditError.conflict }
        if text == name {
            text = new
            definitions += 1
        }
    }
    func field(_ text: inout String, _ location: String) throws {
        try Task.checkCancellation()
        if case .dependencies = action {
            remaining -= text.utf8.count
            guard remaining >= ResourceLimits.workspaceBytes - 256 * 1024 else {
                throw WorkflowError.limit
            }
        }
        guard text.contains("{{") else { return }
        let source = text
        var expected: [String] = []
        let replacing: Bool
        if case .replace = action { replacing = true } else { replacing = false }
        var output = ""
        var start = source.startIndex
        var error: Error?
        let full = NSRange(source.startIndex..., in: source)
        VariableExpansion.template.enumerateMatches(in: source, range: full) { result, _, stop in
            do {
                guard let match = result, match.range(at: 1).length % 2 == 0,
                    let whole = Range(match.range, in: source),
                    let token = Range(match.range(at: 2), in: source),
                    let key = Range(match.range(at: 3), in: source)
                else { return }
                let value = source[key].trimmingCharacters(in: .whitespacesAndNewlines)
                if case .rename(let new) = action, value == new { throw VariableEditError.conflict }
                if replacing {
                    guard expected.count < 10_000 else { throw WorkflowError.limit }
                    expected.append(value)
                }
                if case .dependencies = action {
                    guard references < 2_000, value.utf8.count <= 256 else {
                        throw WorkflowError.limit
                    }
                    references += 1
                    dependencies.insert(value)
                    return
                }
                guard value == name else { return }
                try Task.checkCancellation()
                guard references < 100_000 else { throw WorkflowError.limit }
                let index = references
                references += 1
                let replacement: String
                switch action {
                case .dependencies: return
                case .locate:
                    guard locations.count < 10_000 else { throw WorkflowError.limit }
                    locations.append(location)
                    return
                case .rename(let new):
                    replacement = source[whole.lowerBound..<token.lowerBound] + "{{" + new + "}}"
                case .replace(let target, let environment, let escape):
                    guard index == target else { return }
                    expected.removeLast()
                    if escape {
                        replacement = "\\" + source[whole]
                    } else {
                        let protected = Set(
                            (environment?.variables ?? []).filter {
                                $0.enabled && $0.isMasked == true
                            }.map(\.name))
                        let resolved = try VariableExpansion.resolve(
                            "{{" + name + "}}",
                            values: WorkflowEngine.variables(in: environment), protected: protected)
                        // Never turn text returned by substitution into a new secret/variable lookup.
                        let actual =
                            String(repeating: "\\", count: match.range(at: 1).length / 2) + resolved
                        replacement = VariableExpansion.template.stringByReplacingMatches(
                            in: actual, range: NSRange(actual.startIndex..., in: actual),
                            withTemplate: #"$1$1\\$2"#)
                    }
                }
                remaining -= replacement.utf8.count
                guard remaining >= 0 else { throw WorkflowError.limit }
                output += source[start..<whole.lowerBound]
                output += replacement
                start = whole.upperBound
            } catch let failure {
                error = failure
                stop.pointee = true
            }
        }
        if let error { throw error }
        if start != source.startIndex {
            output += source[start...]
            if replacing {
                var active: [String] = []
                VariableExpansion.template.enumerateMatches(
                    in: output, range: NSRange(output.startIndex..., in: output)
                ) {
                    result, _, stop in
                    guard let match = result, match.range(at: 1).length % 2 == 0,
                        let key = Range(match.range(at: 3), in: output)
                    else { return }
                    active.append(output[key].trimmingCharacters(in: .whitespacesAndNewlines))
                    if active.count > expected.count { stop.pointee = true }
                }
                guard active == expected else { throw VariableEditError.joined }
            }
            text = output
        }
    }

    private func fields(_ inputs: inout [Field], _ label: String) throws {
        for i in inputs.indices {
            try field(&inputs[i].name, "\(label) \(i+1) name")
            try field(&inputs[i].value, "\(label) \(i+1) value")
        }
    }
    private func graphQL(_ input: inout GraphQLConfiguration?, _ label: String) throws {
        guard var data = input else { return }
        try field(&data.query, label + " query")
        try field(&data.variables, label + " variables")
        try field(&data.operationName, label + " operation")
        input = data
    }
    func request(_ draft: inout RequestDraft) throws {
        try field(&draft.url, "URL")
        try fields(&draft.headers, "Header")
        try fields(&draft.parameters, "Query parameter")
        if var path = draft.pathParameters {
            try fields(&path, "Path parameter")
            draft.pathParameters = path
        }
        try field(&draft.body, "Text body")
        try field(&draft.contentType, "Content type")
        if var type = draft.binaryContentType {
            try field(&type, "Binary content type")
            draft.binaryContentType = type
        }
        if var form = draft.formFields {
            try fields(&form, "Form field")
            draft.formFields = form
        }
        if var parts = draft.multipartParts {
            for i in parts.indices {
                let label = "Multipart field \(i+1)"
                try field(&parts[i].name, label + " name")
                try field(&parts[i].value, label + " value")
                try field(&parts[i].contentType, label + " type")
                try field(&parts[i].filename, label + " filename")
            }
            draft.multipartParts = parts
        }
        try graphQL(&draft.graphql, "GraphQL")
        try graphQL(&draft.inactiveGraphQL, "Inactive GraphQL")
        try field(&draft.username, "Username")
        try field(&draft.credential, "Request credential")
        if var key = draft.apiKeyName {
            try field(&key, "API key name")
            draft.apiKeyName = key
        }
        if var outputs = draft.extractions {
            for i in outputs.indices { try definition(&outputs[i].variable) }
            draft.extractions = outputs
        }
        try hook(&draft.preHook, "Before request")
        try hook(&draft.postHook, "After response")
    }

    private func hook(_ hook: inout RequestHook?, _ label: String) throws {
        guard var value = hook else { return }
        let data = Data(value.source.utf8)
        guard let parsed = try? JSONValueParser(data).parse(), case .array = parsed,
            var operations = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            if case .rename = action { throw VariableEditError.hook }
            return
        }
        let count = definitions + references
        func visit(_ nodes: inout [[String: Any]], depth: Int) throws {
            guard depth < 32 else { throw VariableEditError.hook }
            for i in nodes.indices {
                for key in ["name", "value", "equals", "key", "selector"] {
                    guard var text = nodes[i][key] as? String else { continue }
                    if key == "name", (nodes[i]["op"] as? String) != "header" {
                        try definition(&text)
                    } else {
                        try field(&text, label + " hook")
                    }
                    nodes[i][key] = text
                }
                for branch in ["then", "else"] {
                    if var children = nodes[i][branch] as? [[String: Any]] {
                        try visit(&children, depth: depth + 1)
                        nodes[i][branch] = children
                    }
                }
            }
        }
        try visit(&operations, depth: 0)
        guard definitions + references != count else { return }
        if case .locate = action { return }
        if case .replace(let index, _, _) = action,
            !(count..<(definitions + references)).contains(index)
        {
            return
        }
        value.source = String(
            decoding: try JSONSerialization.data(
                withJSONObject: operations,
                options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]), as: UTF8.self)
        try HookRuntime.validate(value)
        hook = value
    }
}
