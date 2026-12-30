import Foundation

/// Immutable bytes from a user grant. A position has meaning only in this snapshot.
/// No bookmark, disk path or model-provided file name is consulted on review.
public struct AgentFileSnapshot: Sendable {
    public let id = UUID()
    public let data: Data
    public let operations: [RequestDraft]
    public let definitions: [APIDefinitionSource]

    public init(data: Data) throws {
        guard data.count <= AgentCapabilityCatalog.discovery.maximumBytes else {
            throw WorkspaceError.tooLarge
        }
        try WorkspaceFile.checkJSONBounds(data)
        guard let root = try JSONValueParser(data).parse().object,
            (root["item"] == nil) != (root["requests"] == nil)
        else { throw AgentMessageInput.Failure.attachment }
        let workspace =
            try root["item"] == nil
            ? WorkspaceFile.decode(data)
            : PostmanImporter.parse(data, discardUploadPaths: true).workspace
        guard AgentCapabilityCatalog.reviewedCount.contains(workspace.requests.count) else {
            throw WorkspaceError.tooLarge
        }
        self.data = data
        operations = workspace.requests
        definitions = workspace.apiDefinitions ?? []
    }
}

extension AgentRequestSummary {
    /// Only for local display. Never forward imported prose to a model or a transcript.
    public static func documentation(for draft: RequestDraft, definitions: [APIDefinitionSource])
        async -> String?
    {
        guard var link = draft.apiLink else { return nil }
        link.checkContract = true
        guard let context = try? APIContractContext(link, definitions: definitions),
            context.method.uppercased() == draft.method.rawValue,
            let text = context.operation["summary"]?.string
                ?? context.operation["description"]?.string,
            !text.isEmpty
        else { return nil }
        return "Linked operation · " + RunConsole.label(String(text.prefix(512)), limit: 512)
            + "\nThe definition does not establish your team’s reason for using it."
    }
}
