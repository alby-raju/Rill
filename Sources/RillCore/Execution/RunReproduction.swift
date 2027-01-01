import Foundation

/// Transient instructions for the HTML exporter. Never accept shell text, input paths,
/// names or variable values from an invocation or a decoded report.
public struct RunReproduction: Sendable {
    /// Structural positions are useful for locating rows, never proof of object identity
    /// after an import or reorder. Unknown legacy formats require an explicit remap too.
    public enum Reference: String, Encodable, Sendable {
        case requestID, positionOnly, unknown
        public init(report: RunReport) {
            switch report.sourceFormat {
            case "native-id-v1": self = .requestID
            case "postman-position-v1": self = .positionOnly
            default: self = .unknown
            }
        }
    }

    public enum Target: Sendable {
        case postman(folder: [Int])
        case postmanRequest([Int])
        case native(collection: UUID?)
        case contract(source: UUID, requests: [UUID])
        case request(UUID)
        case contractCheck(UUID)
        case collection(UUID?)
        case folder(UUID)
    }

    public enum Input: String, CaseIterable, Sendable {
        case server
        case oauthEndpoint = "oauth-endpoint"
        case oauthOrigin = "oauth-origin"
        case oauthClient = "oauth-client-id"
        case oauthSecretName = "oauth-client-secret-name"
        case oauthMethod = "oauth-client-auth"
        case oauthScope = "oauth-scope"
        case oauthCA = "oauth-ca-cert"
        case globals
        case environmentFile = "environment-file"
        case attachments
        case ca = "ca-cert"
        case clientMap = "ssl-client-map"
        case clientOrigin = "ssl-client-origin"
        case certificate = "ssl-client-cert"
        case key = "ssl-client-key"
        case pkcs12 = "ssl-client-p12"
        case passphraseFile = "ssl-passphrase-file"
    }

    public let target: Target
    public let configuration: RunConfiguration
    let savedPositions: [UUID: Int]
    public var environmentID: UUID?
    public var tlsProfileID: UUID?
    public var authProfileID: UUID?
    public var inputs: Set<Input> = []
    public var iterationFormat: IterationData.Format?
    public var timeout: Double?
    public var translateScripts = false
    public var includeSystemRoots = false
    public var reviewTLS = false
    public var configuredOverrides = 0
    public var explicitOverrides = 0
    public var secretBindings = 0

    public init(
        target: Target, configuration: RunConfiguration, environmentID: UUID? = nil,
        savedRequests: [RequestDraft] = []
    ) {
        self.target = target
        self.configuration = configuration
        self.environmentID = environmentID
        savedPositions = Dictionary(
            savedRequests.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first })
    }

    /// A portable expectation and a template, never an executable import.
    /// Only the allowlisted options in template() can become command text.
    public func recipe(for report: RunReport) throws -> Data {
        try RunReportExporter.validate(report)
        struct Recipe: Encodable {
            let kind = "rill.run-recipe"
            let schemaVersion = 1
            let version = RillVersion.number
            let reference: Reference
            let commandTemplate: String
            let notes: [String]
            let expectedPassed: Bool
            let expectedStates: [RunState]
            let instructions =
                "Check the selection and origins offline. Supply fresh local credentials. Run only after review and compare the verdict and ordered attempt states."
        }
        let template = try template()
        let recipe = Recipe(
            reference: Reference(report: report), commandTemplate: template.command,
            notes: template.notes, expectedPassed: report.passed,
            expectedStates: report.outcomes.map(\.state))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(recipe)
    }

    func template() throws -> (command: String, notes: [String]) {
        try configuration.validate()
        guard (0...256).contains(secretBindings), (0...512).contains(configuredOverrides),
            (0...512).contains(explicitOverrides),
            configuredOverrides + explicitOverrides <= 512,
            timeout.map({ $0.isFinite && (1...300).contains($0) }) ?? true
        else { throw WorkflowError.invalidConfiguration }

        var args: [String] = []
        var notes: [String] = []
        func variable(_ name: String) -> String { "\"${RILL_\(name):?}\"" }
        func option(_ name: String, _ value: String) {
            args.append("--" + name)
            args.append(value)
        }
        switch target {
        case .postman(let folder):
            guard folder.count <= 32, folder.allSatisfy({ (0...99999).contains($0) }) else {
                throw WorkflowError.invalidConfiguration
            }
            args = ["run", variable("COLLECTION"), "--format", "postman"]
            if !folder.isEmpty {
                option("folder-pointer", folder.map { "/item/\($0)" }.joined())
                notes.append(
                    "Folder indices are zero-based. Reordering the collection can change the target. Check the selection with --dry-run first."
                )
            }
        case .postmanRequest(let indices):
            guard (1...33).contains(indices.count), indices.allSatisfy({ (0...99999).contains($0) })
            else { throw WorkflowError.invalidConfiguration }
            args = ["run", variable("COLLECTION"), "--format", "postman"]
            option("request-pointer", indices.map { "/item/\($0)" }.joined())
            notes.append(
                "Request indices are zero-based. Reordering the collection can change the target. Check the selection with --dry-run first."
            )
        case .native(let collection):
            args = ["run", variable("WORKSPACE"), "--format", "native"]
            if let collection { option("collection", collection.uuidString) }
        case .contract(let source, let requests):
            guard requests.count <= 256 else { throw WorkflowError.limit }
            args = ["contract-run", source.uuidString]
            for id in requests { option("request-id", id.uuidString) }
        case .request(let id): args = ["run-request", id.uuidString]
        case .contractCheck(let id): args = ["contract-check", id.uuidString]
        case .collection(let id): args = ["run-collection", id?.uuidString ?? "--all-saved"]
        case .folder(let id): args = ["run-folder", id.uuidString]
        }
        if args.first != "run" {
            option("workspace", variable("WORKSPACE"))
        }
        if let environmentID { option("environment", environmentID.uuidString) }
        if let tlsProfileID { option("tls", tlsProfileID.uuidString) }
        if let authProfileID { option("auth-profile", authProfileID.uuidString) }
        for input in Input.allCases where inputs.contains(input) {
            option(
                input.rawValue,
                variable(input.rawValue.uppercased().replacingOccurrences(of: "-", with: "_")))
        }
        if secretBindings > 0 {
            for index in 1...secretBindings { option("secret-env", variable("BINDING_\(index)")) }
            notes.append(
                "Supply each binding as VARIABLE=ENV_NAME and set its process secret separately.")
        }
        if includeSystemRoots { args.append("--include-system-roots") }
        if translateScripts { args.append("--translate-scripts") }
        if configuration.cookieSession == true { args.append("--cookies") }
        if let iterationFormat {
            option("iteration-data", variable("ITERATION_DATA"))
            option("iteration-data-format", iterationFormat.rawValue)
        } else if configuration.iterations != 1 {
            option("iterations", String(configuration.iterations))
        }
        if configuration.executionLimit != RunConfiguration().executionLimit {
            option("execution-limit", String(configuration.executionLimit))
        }
        if configuration.delayMilliseconds > 0 {
            option("delay", String(configuration.delayMilliseconds))
        }
        if configuration.retries > 0 { option("retries", String(configuration.retries)) }
        if configuration.retryDelayMilliseconds > 0 {
            option("retry-delay", String(configuration.retryDelayMilliseconds))
        }
        if !configuration.stopOnFailure { args.append("--continue-on-failure") }
        if let timeout { option("timeout", String(timeout)) }
        if let seed = configuration.seed { option("seed", String(seed)) }
        if let timestamp = configuration.seedTimestamp { option("seed-time", String(timestamp)) }
        if let deadline = configuration.totalDeadlineSeconds {
            option("deadline", String(deadline))
        }
        // A config may expand to more options than fit in the CLI's 512 arguments.
        // Keep config-supplied values out of the process argument list in every case.
        let combine = args.count + 2 * explicitOverrides + (configuredOverrides > 0 ? 2 : 0) > 512
        let count = configuredOverrides + (combine ? explicitOverrides : 0)
        if count > 0 {
            option("config", variable("OVERRIDES_CONFIG"))
            notes.append(
                "Use a new version 1 run config containing only the original \(count) env-var entries in order. Omit output paths and flags."
            )
        }
        if !combine && explicitOverrides > 0 {
            for index in 1...explicitOverrides { option("env-var", variable("OVERRIDE_\(index)")) }
            notes.append(
                "Each numbered override holds an original KEY=value pair, in order. Shell arguments may be visible to other processes."
            )
        }
        if reviewTLS {
            notes.append(
                "The original run allowed insecure TLS. This command omits that permission. Review the trust settings before reproducing."
            )
        }
        return ("rill " + args.joined(separator: " "), notes)
    }
}
