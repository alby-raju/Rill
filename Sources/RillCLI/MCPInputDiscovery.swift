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
        "When moreInputs is true, call list_targets with the exact requestID or collectionID and use nextInputOffset for subsequent pages. Use only inputs listed for the chosen requestID, location and name. If a requested field is absent and moreInputs is false, explain that the override is unavailable. Stop without checking paths or substituting the unmodified request. Use check_path_value only to verify a public resource ID in a fixed path."

    let inventory: ProjectAudit.TargetInventory
    let inputs: [ReviewedInputDescriptor]
    let truncated: Bool
    let contracts: [UUID]
    let nextInputOffset: Int?
    struct InputSummary: Encodable {
        let requestID: UUID
        let editable: Int
        let unconfigured: Int
    }
    let inputSummary: [InputSummary]?
    private enum Key: CodingKey {
        case inputs, moreInputs, inputGuidance, linkedContracts, nextInputOffset, inputSummary
    }

    init(_ targets: ProjectAudit.TargetInventory, snapshot: Data, filter: JSONValue) throws {
        guard let fields = filter.object,
            Set(fields.keys).isSubset(of: ["requestID", "collectionID", "inputOffset"]),
            filter["requestID"] == nil || filter["collectionID"] == nil
        else { throw ReviewError.input }
        let offset: Int
        if let value = filter["inputOffset"] {
            guard case .number(let raw) = value, let n = Int(raw), (0...1_000_000).contains(n)
            else { throw ReviewError.input }
            offset = n
        } else {
            offset = 0
        }
        let selection = MCPSelection(object: filter)
        let workspace = try WorkspaceFile.decode(snapshot)
        let requests: [RequestDraft]
        if filter["requestID"] != nil {
            let id = try selection.id("requestID")
            requests = workspace.requests.filter { $0.id == id }
            guard requests.count == 1 else { throw ReviewError.input }
        } else if filter["collectionID"] != nil {
            let id = try selection.id("collectionID")
            guard workspace.collections.contains(where: { $0.id == id }) else {
                throw ReviewError.input
            }
            requests = workspace.requests.filter { $0.collectionID == id }
        } else {
            requests = workspace.requests
        }
        inventory = targets.scoped(
            to: Set(requests.map(\.id)),
            filter: filter["requestID"] != nil || filter["collectionID"] != nil)
        let env = try workspace.selectedEnvironmentID.map {
            try EnvironmentResolver.resolve($0, in: workspace.environments)
        }
        let descriptors = ReviewedInputDescriptor.describe(
            requests, environment: env, maximum: 513, offset: offset)
        inputs = Array(descriptors.prefix(512))
        truncated = descriptors.count > 512
        nextInputOffset = truncated ? offset + 512 : nil
        // Never imply a request has fixed inputs from a partial descriptor page.
        if offset == 0, !truncated, requests.count <= 64 {
            let byRequest = Dictionary(grouping: descriptors, by: \.requestID)
            inputSummary = requests.map { request in
                let fields = byRequest[request.id] ?? []
                return InputSummary(
                    requestID: request.id, editable: fields.count,
                    unconfigured: fields.filter { !$0.configured }.count)
            }
        } else {
            inputSummary = nil
        }
        contracts = requests.filter { $0.apiLink?.checkContract == true }.map(\.id)
    }

    func encode(to encoder: Encoder) throws {
        try inventory.encode(to: encoder)
        var extra = encoder.container(keyedBy: Key.self)
        try extra.encodeIfPresent(nextInputOffset, forKey: .nextInputOffset)
        try extra.encodeIfPresent(inputSummary, forKey: .inputSummary)
        try extra.encode(inputs, forKey: .inputs)
        try extra.encode(truncated, forKey: .moreInputs)
        try extra.encode(contracts, forKey: .linkedContracts)
        try extra.encode(
            Self.inputGuidance
                + " Only editable names are shown, never values. Configured flags refer to the selected environment. Preview for another environment.",
            forKey: .inputGuidance)
    }
}
