import Foundation
import RillCore

enum MCPPathCheck {
    static let purpose =
        "Compare a public resource ID supplied by the user with fixed path segments. A match cannot verify or set a named field. Never use this tool for missing overrides or secrets. Requires human confirmation. No requests."

    static func check(_ input: JSONValue, snapshot: Data, confirm: MCPTransport.Confirm)
        async throws -> Data
    {
        guard input.object?.count == 1, let value = input["value"]?.string,
            MissingReviewedInput.canRequest(value), value.utf8.count <= 64,
            ![".", ".."].contains(value)
        else { throw ReviewError.input }
        let question =
            "Check for the exact public segment “\(value)” in saved request paths? Only matching request IDs will be shared. No network traffic or changes."
        try await confirm(.comparePath, question)
        try Task.checkCancellation()
        let workspace = try WorkspaceFile.decode(snapshot)
        let matches = workspace.requests.compactMap { request -> UUID? in
            ReviewedInputDescriptor.pathSegments(request.url).contains(Substring(value))
                ? request.id : nil
        }
        struct Match: Encodable {
            let matchingRequestIDs: [UUID]
            let sendsRequests = false
            let scope =
                "A match confirms a literal path segment only. It cannot identify a field or change any input. Do not add an override to that segment."
        }
        return try JSONEncoder().encode(Match(matchingRequestIDs: matches))
    }
}

struct MCPInputUnavailable: Error {
    let request: RequestDraft
    let environment: RillCore.Environment?
}

struct MCPTargets: Encodable {
    static let inputGuidance =
        "Use only inputs listed for the chosen requestID, location and name. If a requested field is absent and moreInputs is false, explain that the override is unavailable. Stop without checking paths or substituting the unmodified request. Use check_path_value only to verify a public resource ID in a fixed path."

    let inventory: ProjectAudit.TargetInventory
    let inputs: [ReviewedInputDescriptor]
    let truncated: Bool
    let contracts: [UUID]
    private enum Key: CodingKey { case inputs, moreInputs, inputGuidance, linkedContracts }

    init(_ targets: ProjectAudit.TargetInventory, snapshot: Data) throws {
        inventory = targets
        let workspace = try WorkspaceFile.decode(snapshot)
        let env = try workspace.selectedEnvironmentID.map {
            try EnvironmentResolver.resolve($0, in: workspace.environments)
        }
        let fields = ReviewedInputDescriptor.describe(
            workspace.requests, environment: env, maximum: 513)
        inputs = Array(fields.prefix(512))
        truncated = fields.count > 512
        contracts = workspace.requests.filter { $0.apiLink?.checkContract == true }.map(\.id)
    }

    func encode(to encoder: Encoder) throws {
        try inventory.encode(to: encoder)
        var extra = encoder.container(keyedBy: Key.self)
        try extra.encode(inputs, forKey: .inputs)
        try extra.encode(truncated, forKey: .moreInputs)
        try extra.encode(contracts, forKey: .linkedContracts)
        try extra.encode(
            Self.inputGuidance
                + " Only editable names are shown, never values. Configured flags refer to the selected environment. Preview for another environment.",
            forKey: .inputGuidance)
    }
}
