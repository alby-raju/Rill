import Foundation

/// Only static, first-party action descriptions go to the model. The workbench
/// that advertises a capability owns its implementation and final review.
public struct AgentCapability: Codable, Equatable, Sendable {
    public enum Arguments: String, Codable, Sendable {
        case none, target, value, targetAndValue
    }

    public let arguments: Arguments
    public let id: String
    public let detail: String

    public init(_ id: String, _ detail: String, arguments: Arguments = .none) {
        self.arguments = arguments
        self.id = id
        self.detail = detail
    }

    static func catalog(_ tools: [Self]) -> String {
        tools.map { "\($0.id): \($0.detail)" }.joined(separator: "\n")
    }
}

/// An untrusted proposal, never executable by a provider. Neither a model nor
/// earlier chat history can introduce an object title as the user's selection.
public struct AgentToolCall: Equatable, Sendable {
    public let tool: String
    public let target: String
    public let value: String
    public let valueIsGrounded: Bool

    init(_ object: JSONValue, user: String, capabilities: [AgentCapability]) throws {
        guard object.object?.count == 4, let tool = object["tool"]?.string,
            let descriptor = capabilities.first(where: { $0.id == tool }),
            let target = object["target"]?.string, let value = object["value"]?.string,
            target.isEmpty || descriptor.arguments == .target
                || descriptor.arguments == .targetAndValue,
            value.isEmpty || descriptor.arguments == .value
                || descriptor.arguments == .targetAndValue,
            [target, value].allSatisfy({
                $0.utf8.count <= 256 && $0.rangeOfCharacter(from: .controlCharacters) == nil
            }),
            target.isEmpty || AgentWorkspaceAction.titleSpan(target, in: user) != nil
        else { throw AgentPlanner.Failure.response }
        self.tool = tool
        self.target = target
        self.value = value
        // An identifier such as “Endpoint 10” does not also supply a 10s timeout.
        valueIsGrounded =
            AgentWorkspaceAction.maskingTitles(in: user, first: value, second: target) != nil
    }
}
