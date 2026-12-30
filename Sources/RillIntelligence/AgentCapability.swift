import Foundation
import RillCore

/// Only static, first-party action descriptions go to the model. The workbench
/// that advertises a capability owns its implementation and final review.
public struct AgentCapability: Codable, Equatable, Sendable {
    public enum Arguments: String, Codable, Sendable {
        case none, target, value, targetAndValue
    }

    public enum ValueFormat: String, Codable, Sendable { case text, integer }
    public let valueFormat: ValueFormat
    public enum IntegerUnit: String, Codable, Sendable {
        case seconds = "s"

        // The model still returns the unchanged integer. Match a complete
        // quantity or an attributive compound without converting units.
        func literals(for value: String) -> [String] {
            switch self {
            case .seconds: [value + rawValue, value + "-second", value]
            }
        }
    }
    public let integerUnit: IntegerUnit?
    public enum DraftSource: String, Codable, Sendable {
        case blank = "new blank draft"
        case copy = "copy an existing request"
    }
    public let draftSource: DraftSource?
    /// A new title is a value. It must never be resolved as an existing target.
    public enum Creation: String, Sendable {
        case workspace, collection, environment, request, mock
    }
    public var creation: Creation? {
        guard effect == .change, confirmationPurpose == nil else { return nil }
        switch (id, arguments) {
        case ("createRequest", .targetAndValue): return .request
        case ("createWorkspace", .value): return .workspace
        case ("createCollection", .value): return .collection
        case ("createEnvironment", .value): return .environment
        case ("createMockProject", .value), ("createMockProjectOnPort", .targetAndValue):
            return .mock
        default: return nil
        }
    }
    public enum Effect: String, Codable, Sendable { case inspect, navigate, change }
    public let referenceKind: AgentWorkspaceContext.Kind?
    /// Additional scrutiny for operations that hand off to a separate native confirmation.
    public let confirmationPurpose: String?
    public let effect: Effect
    public let arguments: Arguments
    public let id: String
    public let detail: String

    /// Saved requests and collections can be referenced again in a later turn.
    /// Environment inspection always needs a literal name.
    public static let workspaceInspections: [Self] =
        AgentCapabilityCatalog.Inspection.allCases.map { inspection in
            let reference: AgentWorkspaceContext.Kind? =
                switch inspection.target {
                case .collection: .collection
                case .request: .request
                case .environment, nil: nil
                }
            return Self(
                inspection.rawValue, inspection.detail,
                arguments: inspection.target == nil ? .none : .target,
                effect: .inspect, referenceKind: reference)
        }

    /// An offer can only carry a panel destination or a new local item.
    /// It cannot target an existing object, run a request or replace a review.
    package var supportsOffer: Bool {
        guard confirmationPurpose == nil else { return false }
        if effect == .navigate { return arguments == .none && referenceKind == nil }
        switch creation {
        case .collection, .environment, .mock: return referenceKind == nil
        case .request: return referenceKind == .collection && draftSource == .blank
        case .workspace, nil: return false
        }
    }

    public init(
        _ id: String, _ detail: String, arguments: Arguments = .none, effect: Effect = .change,
        referenceKind: AgentWorkspaceContext.Kind? = nil, confirmationPurpose: String? = nil,
        valueFormat: ValueFormat = .text, integerUnit: IntegerUnit? = nil,
        draftSource: DraftSource? = nil
    ) {
        self.integerUnit = integerUnit
        self.draftSource = draftSource
        self.valueFormat = valueFormat
        self.confirmationPurpose = confirmationPurpose
        self.referenceKind = referenceKind
        self.effect = effect
        self.arguments = arguments
        self.id = id
        self.detail = detail
    }

    /// Static descriptors contain no titles or arguments from the workspace.
    static func advertise(
        _ tools: [Self], features: Set<ModelProfile.Feature>,
        topics: [String], compact: Bool
    ) -> String {
        let header = features.map(\.rawValue).sorted().joined(separator: ",")
        // Smaller adapters receive the same full typed descriptors on ModelInput.
        // Suppress redundant argument labels on plain, argument-free navigation.
        let rows = tools.map { tool in
            if compact && tool.arguments == .none && tool.effect == .navigate {
                return "\(tool.id): \(tool.detail)"
            }
            let kind = tool.referenceKind.map { " " + $0.rawValue } ?? ""
            let value = tool.valueFormat == .integer ? " digits only" : ""
            return
                "\(tool.id) [\(tool.effect.rawValue) \(tool.arguments.rawValue)\(kind)\(value)] \(tool.detail)"
        }
        return ([header] + rows + ["Help: " + topics.joined(separator: " ")]).joined(
            separator: "\n")
    }

    package static func catalog(_ tools: [Self]) -> String {
        tools.map { "\($0.id): \($0.detail)" }.joined(separator: "\n")
    }
}

/// An untrusted proposal, never executable by a provider. Neither a model nor
/// earlier chat history can introduce an object title as the user's selection.
public struct AgentToolCall: Equatable, Sendable {
    public enum Reference: String, Sendable { case current = "$current", previous = "$previous" }
    public let reference: Reference?
    public let tool: String
    public let target: String
    public let collection: String
    public let value: String
    /// Valid only on a new request. This can never change the selected tab's method.
    public let draftMethod: HTTPMethod?
    public var valueIsGrounded: Bool { valueLiteral != nil }
    // Reserve the actual user-supplied token when checking sibling steps in a plan.
    let valueLiteral: String?
    // Only for local verification of a named subject against the current inventory.
    let titleSource: String?

    /// The host can suggest a relevant panel after an approved action.
    /// A plain answer or a receipt string can never supply this destination.
    package init?(panel: AgentCapability) {
        guard panel.effect == .navigate, panel.supportsOffer else { return nil }
        tool = panel.id
        target = ""
        collection = ""
        value = ""
        draftMethod = nil
        reference = nil
        valueLiteral = nil
        titleSource = nil
    }

    func canOffer(in tools: [AgentCapability]) -> Bool {
        guard let descriptor = tools.first(where: { $0.id == tool }),
            descriptor.supportsOffer, reference == nil, collection.isEmpty
        else { return false }
        return descriptor.arguments == .none || valueIsGrounded
            || (descriptor.creation == .request && value.isEmpty)
    }

    init(_ object: JSONValue, user: String, capabilities: [AgentCapability]) throws {
        let parent = object["collection"]?.string
        let method = object["method"]?.string
        guard object.object?.count == 4 + (parent == nil ? 0 : 1) + (method == nil ? 0 : 1),
            let tool = object["tool"]?.string,
            let descriptor = capabilities.first(where: { $0.id == tool }),
            method == nil || descriptor.creation == .request,
            let target = object["target"]?.string, let value = object["value"]?.string,
            target.isEmpty || descriptor.arguments == .target
                || descriptor.arguments == .targetAndValue,
            value.isEmpty || descriptor.arguments == .value
                || descriptor.arguments == .targetAndValue,
            descriptor.valueFormat != .integer
                || (Int(value) != nil && value.utf8.allSatisfy { (48...57).contains($0) }),
            [target, value, parent ?? ""].allSatisfy({
                $0.utf8.count <= 256 && $0.rangeOfCharacter(from: .controlCharacters) == nil
            }),
            target.isEmpty
                || (descriptor.referenceKind != nil && Reference(rawValue: target) != nil)
                || AgentWorkspaceAction.titleSpan(target, in: user) != nil
        else { throw ProposalFailure.response }
        reference = Reference(rawValue: target)
        if let parent {
            guard !parent.isEmpty, descriptor.referenceKind == .request,
                reference == nil,
                AgentWorkspaceAction.maskingTitles(in: user, first: target, second: parent) != nil
            else { throw ProposalFailure.response }
        }
        collection = parent ?? ""
        titleSource =
            descriptor.referenceKind != nil && !target.isEmpty && reference == nil
            ? user : nil
        self.tool = tool
        self.target = target
        if descriptor.creation != nil, descriptor.valueFormat == .text, !value.isEmpty {
            guard let span = AgentWorkspaceAction.titleSpan(value, in: user),
                let literal = user.range(of: value, options: .caseInsensitive, range: span)
            else { throw ProposalFailure.response }
            self.value = String(user[literal])
        } else {
            self.value = value
        }
        // An identifier such as “Endpoint 10” does not also supply a 10s timeout.
        let name = reference == nil ? target : ""
        if descriptor.creation == .request {
            // Reserve title spans first. A request named "Delete" or a collection
            // named "Post" cannot also supply the HTTP method of the new draft.
            let names = [value, name].filter { !$0.isEmpty }
            let remaining: String
            if let first = names.first {
                guard
                    let masked = AgentWorkspaceAction.maskingTitles(
                        in: user, first: first, second: names.count == 2 ? names[1] : "")
                else { throw ProposalFailure.response }
                remaining = masked
            } else {
                remaining = user
            }
            let verbs = AgentWorkspaceAction.draftMethodLiterals(in: remaining)
            if let method {
                // A provider may identify a method written in mixed case. The
                // proposed argument must still be canonical and independently grounded.
                guard
                    (verbs.isEmpty && method == "GET")
                        || AgentWorkspaceAction.methodLiterals(in: remaining).contains(method)
                else { throw ProposalFailure.response }
                draftMethod = HTTPMethod(rawValue: method)
            } else {
                guard verbs.count <= 1 else { throw ProposalFailure.response }
                draftMethod = verbs.first.flatMap(HTTPMethod.init(rawValue:)) ?? .GET
            }
        } else {
            draftMethod = nil
        }
        if descriptor.valueFormat == .integer {
            let source =
                name.isEmpty
                ? user
                : AgentWorkspaceAction.maskingTitles(
                    in: user, first: name, second: collection)
            // Decimal and grouping separators join digits even though ordinary
            // title matching treats them as punctuation. Never split a quantity.
            let numbers = source?.replacingOccurrences(
                of: #"[.,](?=[0-9])"#, with: "_", options: .regularExpression)
            valueLiteral = numbers.flatMap { text in
                (descriptor.integerUnit?.literals(for: value) ?? [value]).first {
                    AgentWorkspaceAction.titleSpan($0, in: text) != nil
                }
            }
        } else {
            valueLiteral =
                AgentWorkspaceAction.maskingTitles(
                    in: user, first: value, second: name, third: collection) == nil ? nil : value
        }
    }
}
