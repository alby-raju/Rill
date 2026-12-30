import Foundation

/// Provider-neutral selection and result contract. Each adapter renders its own invocation.
public struct AgentWorkflow: Encodable, Sendable {
    public struct Input: Encodable, Sendable {
        static let file = Self("file", "path", "Authorized local project JSON")
        public let name: String
        public let type: String
        public let source: String
        public let minimum: Int?
        public let maximum: Int?

        init(_ name: String, _ type: String, _ source: String, bounds: ClosedRange<Int>? = nil) {
            self.name = name
            self.type = type
            self.source = source
            minimum = bounds?.lowerBound
            maximum = bounds?.upperBound
        }

    }

    public let id: String
    public let operation: AgentCapabilityCatalog.Operation
    public let previewTool: String
    public let executionTool: String
    public let format: String
    public let purpose: String
    public let inputs: [Input]
    public let previewKind: String
    public let resultKind: String
    public let effects: [AgentCapabilityCatalog.Effect]

    private init(
        _ id: String, _ operation: AgentCapabilityCatalog.Operation, _ purpose: String,
        _ selector: Input, postman: Bool = false
    ) {
        self.id = id
        self.operation = operation
        previewTool = operation.previewTool
        executionTool = operation.executionTool
        self.purpose = purpose
        let file = Input.file
        let plan = Input("planID", "string", "Exact preview planID for interactive confirmation")
        var fields = [file, selector]
        if postman {
            format = "postman"
            previewKind = "rill.offline-run-plan"
        } else {
            format = "native"
            previewKind = "rill.saved-run-plan"
            let environment = Input("environmentID", "uuid", "environments[].id")
            fields.append(environment)
        }
        if operation == .load {
            let count = Input(
                "count", "integer", "Approved total requests",
                bounds: AgentCapabilityCatalog.reviewedCount)
            let concurrency = Input(
                "concurrency", "integer", "Maximum in flight",
                bounds: AgentCapabilityCatalog.reviewedConcurrency)
            let ramp = Input(
                "rampMilliseconds", "integer", "Ramp in milliseconds",
                bounds: AgentCapabilityCatalog.reviewedRampMilliseconds)
            fields += [count, concurrency, ramp]
        }
        inputs = fields + [plan]
        resultKind = operation == .load ? "rill.load-result" : "rill.run-result"
        effects = [.network, .credentials]
    }

    public static let all: [Self] = {
        let request = Input("requestID", "uuid", "requests[].id")
        return [
            Self("native-request", .request, "Run one saved Rill request", request),
            Self(
                "native-collection", .collection, "Run one saved Rill collection",
                Input("collectionID", "uuid", "collections[].id")),
            Self("native-load", .load, "Load test one saved Rill request", request),
            Self(
                "postman-request", .request, "Run one Postman request",
                Input("pointer", "string", "requests[].pointer"), postman: true),
            Self(
                "postman-folder", .collection, "Run one Postman folder",
                Input("pointer", "string", "collections[].pointer"), postman: true),
        ]
    }()
}
