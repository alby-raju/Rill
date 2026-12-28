import Foundation

/// The only result of a local inspection that may cross a provider boundary.
/// The host keeps display strings, object IDs, arguments and inventory entries.
public struct ToolObservation: Codable, Equatable, Sendable {
    public let tool: String
    public let count: Int?
    public let subject: AgentWorkspaceContext.Kind?
    public let needsClarification: Bool

    public init(
        tool: String, count: Int? = nil, subject: AgentWorkspaceContext.Kind? = nil,
        needsClarification: Bool = false
    ) {
        self.tool = tool
        self.count = count
        self.subject = subject
        self.needsClarification = needsClarification
    }

    public var summary: String {
        var fields = [tool]
        if let count { fields.append("count \(count)") }
        if let subject { fields.append("discussed \(subject.rawValue)") }
        fields.append(needsClarification ? "waiting for clarification" : "shown locally")
        return fields.joined(separator: " · ")
    }

    func feedback() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return "\nHost tool result: " + String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

/// The adapter sees only ModelInput. It cannot capture the reader, invoke a host action
/// directly or mint observations by returning JSON with the same fields.
public typealias ToolReader = @Sendable (AgentToolCall) async throws -> ToolObservation
