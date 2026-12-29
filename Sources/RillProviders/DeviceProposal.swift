import Foundation
import FoundationModels
import RillIntelligence

@available(macOS 26.0, *)
@Generable
struct DeviceEffect {
    @Guide(
        description: "Does the user want to initiate or veto the described task?",
        .anyOf(["initiate", "veto"]))
    var effect: String
}

@available(macOS 26.0, *)
@Generable
struct DeviceAnswer { var message: String }

enum DeviceScope: String {
    case current = "current open tab"
    case previous = "previously discussed item"
    case named = "specific name"
    case allCollections = "all saved collections"
    case attachment = "attached file"
    case address = "pasted URL"
    case unspecified

    static func options(for input: ModelInput, kind: AgentWorkspaceContext.Kind?, workspace: Bool)
        -> [DeviceScope]
    {
        var options: [DeviceScope] = []
        if workspace || kind != nil {
            if let active = input.activeItem, kind == nil || kind == active {
                options.append(.current)
            }
            if input.hasPrevious && (kind == nil || input.previousItem == kind) {
                options.append(.previous)
            }
        }
        options.append(.named)
        if workspace && kind == nil {
            options.append(.allCollections)
            if input.hasAttachment { options.append(.attachment) }
            if input.hasAddress { options.append(.address) }
        }
        options.append(.unspecified)
        return options
    }
}

enum DeviceGroupScope: String, CaseIterable {
    case current = "members of the open collection"
    case workspace = "every collection across the workspace"
    case other = "another target or unclear"

    func confirmed(in options: [DeviceSubject]) throws -> DeviceSubject {
        let role: DeviceScope
        switch self {
        case .current: role = .current
        case .workspace: role = .allCollections
        case .other: throw ProposalFailure.localContext
        }
        guard let confirmed = options.first(where: { $0.role == role }) else {
            throw ProposalFailure.localContext
        }
        return confirmed
    }
}

/// A constrained choice can refer to a phrase in this message. The model
/// chooses the role, title and optional parent together. No membership is
/// inferred here, and local resolution still rejects ambiguity and stale data.
struct DeviceSubject {
    let role: DeviceScope
    let mention: ModelInput.Mention?
    let parent: String

    init(_ role: DeviceScope, mention: ModelInput.Mention? = nil, parent: String = "") {
        self.role = role
        self.mention = mention
        self.parent = parent
    }

    var label: String {
        mention?.label(parent: parent) ?? role.rawValue
    }

    static func options(for input: ModelInput, kind: AgentWorkspaceContext.Kind?, workspace: Bool)
        -> [Self]
    {
        let roles = DeviceScope.options(for: input, kind: kind, workspace: workspace)
        var candidates = [Self]()
        for item in input.mentions where item.kind == kind || (kind == nil && workspace) {
            if item.kind == .request {
                for group in input.mentions
                where group.kind == .collection && item.name != group.name {
                    candidates.append(Self(.named, mention: item, parent: group.name))
                }
            }
            candidates.append(Self(.named, mention: item))
        }
        return candidates + roles.map { Self($0) }
    }
}

@available(macOS 26.0, *)
@Generable
struct DeviceUnfocusedSubject {
    @Guide(
        description: "What did the user specify? A collection is a single group of requests.",
        .anyOf(["unspecified", "request", "collection", "all collections"]))
    var kind: String
    @Guide(description: "Did the user explicitly ask to include every collection in the workspace?")
    var everyGroup: Bool

    var target: DeviceTarget {
        // No named item matched. A singular kind can only narrow the picker.
        switch kind {
        case "request": .request(name: "", collection: "")
        case "collection", "all collections": everyGroup ? .allCollections : .collection(name: "")
        default: .unspecified
        }
    }
}

@available(macOS 26.0, *)
@Generable
struct DeviceTitle {
    var name: String
}

/// A new resource's name and its containing collection are different arguments.
/// Neither field can be populated from a previously selected request.
@available(macOS 26.0, *)
@Generable
struct DeviceNewRequest {
    @Guide(description: "Exact new request title, omitting the HTTP method. Omit if unnamed.")
    var name: String?
    @Guide(description: "Only a separately specified destination collection name. Omit if absent.")
    var collection: String?
}

@available(macOS 26.0, *)
@Generable
struct DeviceInteger {
    @Guide(description: "The new number from the latest user message only.")
    var value: Int
}

@available(macOS 26.0, *)
@Generable
struct DeviceMock {
    @Guide(description: "Only the explicit project title, omitting generic terms and pronouns.")
    var name: String?
    @Guide(description: "The requested integer port, if supplied.")
    var port: Int?
}

@available(macOS 26.0, *)
@Generable
struct DeviceToolValue {
    var value: String
}

// Only the host can resolve a quoted title against the current workspace.
@available(macOS 26.0, *)
@Generable
struct DeviceReference {
    @Guide(description: "Copy just the proper name, without surrounding words.")
    var title: String
    @Guide(
        description: "Type of item named in the message.",
        .anyOf(["request", "collection", "unknown"]))
    var subject: String
    @Guide(description: "Only for a request with a separately named parent collection.")
    var parent: String?

    func target() throws -> DeviceTarget {
        let parent = parent ?? ""
        guard !title.isEmpty else { throw ProposalFailure.response }
        switch subject {
        case "request": return .request(name: title, collection: parent)
        case "collection" where parent.isEmpty: return .collection(name: title)
        case "unknown": return .named(name: title, collection: parent)
        default: throw ProposalFailure.response
        }
    }
}

@available(macOS 26.0, *)
@Generable
struct DeviceVolume {
    @Guide(
        description:
            "Run one or more calls, use stress test only for explicit load tests, decline for prohibitions, tutorials and past outcomes.",
        .anyOf(["run", "stress test", "decline"]))
    var mode: String
    var requested: Bool { mode == "run" || mode == "stress test" }
    @Guide(
        description:
            "Total calls per request across ALL batches. Preserve the requested total before considering parallelism. One for a normal run or one pass over a group. Zero for an unspecified load test."
    )
    var count: Int
    @Guide(
        description:
            "Maximum simultaneous calls within that total. One for a single run or a series in order. Zero if unclear."
    )
    var concurrency: Int

    /// Present both role assignments even if one would be out of bounds.
    /// Reversing an invalid instruction to make it valid would change traffic.
    static func alternatives(in user: String, target: DeviceTarget) -> [Self] {
        let text: String
        switch target {
        case .request(let name, let parent), .named(let name, let parent):
            text = AgentWorkspaceAction.maskingTitles(in: user, first: name, second: parent) ?? user
        case .collection(let name):
            text = AgentWorkspaceAction.maskingTitles(in: user, first: name, second: "") ?? user
        default: text = user
        }
        let numbers = AgentConversation.runLiterals(in: text).sorted()
        // Keep the ordinary run / explicit single-sample load distinction.
        if numbers == [1] { return [] }
        guard let first = numbers.first, numbers.count <= 2 else { return [] }
        let second = numbers.last ?? first
        return [
            Self(mode: "run", count: first, concurrency: numbers.count == 1 ? 1 : second),
            Self(mode: "run", count: second, concurrency: first),
        ]
    }

    var label: String { "\(count) total calls per request, \(concurrency) at a time" }

    func step(_ target: DeviceTarget) throws -> DeviceStep {
        guard requested else { throw ProposalFailure.response }
        // All repeats use the stricter load contract. Never drop extra calls,
        // ignore invalid controls, or downgrade a one-sample load test.
        if mode == "run", count == 1, concurrency == 1 { return .run(target) }
        return .load(target: target, count: count, concurrency: concurrency)
    }
}

@available(macOS 26.0, *)
@Generable
struct DeviceChange {
    @Guide(
        description: "Type of change. Distinguish literal text from a structured JSON payload.",
        .anyOf([
            "HTTP method", "plain text body", "JSON body", "remove body", "set header",
            "remove header", "set TLS profile", "clear TLS profile", "choose a TLS profile",
        ]))
    var field: String
    @Guide(
        description:
            "The new HTTP method, complete body, header value or TLS profile name. Return the actual content, without markdown. Use a blank for a removal."
    )
    var value: String
    @Guide(description: "Header name, only for header operations.")
    var header: String?

    func change() throws -> DeviceEdit {
        switch field {
        case "HTTP method": return .method(value: value)
        case "JSON body": return .json(value: value)
        case "plain text body": return .text(value: value)
        case "remove body": return .removeBody
        case "set header":
            guard let header else { throw ProposalFailure.response }
            return .setHeader(name: header, value: value)
        case "remove header":
            guard let header else { throw ProposalFailure.response }
            return .removeHeader(name: header)
        case "set TLS profile": return .setTLSProfile(name: value)
        case "clear TLS profile": return .removeTLSProfile
        case "choose a TLS profile": return .chooseTLSProfile
        default: throw ProposalFailure.response
        }
    }

}

@available(macOS 26.0, *)
@Generable
struct DeviceEvidence {
    @Guide(.count(1...4))
    var handles: [String]
}

// Keep the generated alternatives disjoint. A single run has no sample controls,
// and neither a nested plan nor a control action is representable as a plan step.
@available(macOS 26.0, *)
@Generable
enum DeviceProposal {
    case finish
    case offerPanel(tool: String)
    case acceptOffer
    case reviewPending
    case answer(message: String)
    case unverifiedAnswer
    case outside
    case withdraw
    case resume
    case details(DeviceRead)
    case single(DeviceStep)
    case plan(DevicePlan)
}

@available(macOS 26.0, *)
@Generable
struct DeviceRead {
    @Guide(.anyOf(["actions", "receipts", "help"]))
    var section: String
    @Guide(.range(0...7))
    var page: Int
}

@available(macOS 26.0, *)
@Generable
struct DevicePlan {
    @Guide(.count(2...4))
    var steps: [DeviceStep]

    /// Ordered proposals get the same refusal checks as standalone actions.
    func confirmationPurposes(in tools: [AgentCapability]) -> [String] {
        steps.compactMap { step in
            switch step {
            case .run: "send an API request"
            case .load: "perform a load test"
            case .application(let id, _, _, _):
                tools.first { $0.id == id }?.confirmationPurpose
            default: nil
            }
        }
    }
}

@available(macOS 26.0, *)
@Generable
enum DeviceStep {
    case help(topic: String)
    case evidence(handles: [String])
    case application(tool: String, target: String, value: String, collection: String? = nil)
    case explain(DeviceTarget)
    case results(DeviceTarget)
    case run(DeviceTarget)
    case load(target: DeviceTarget, count: Int, concurrency: Int)
    case edit(target: DeviceTarget, edit: DeviceEdit)
}

@available(macOS 26.0, *)
@Generable
enum DeviceTarget {
    case current
    case previous
    case attachment
    case address
    case allCollections
    case unspecified
    case request(name: String, collection: String)
    case named(name: String, collection: String)
    case collection(name: String)

    func requestArguments() throws -> (String, String?) {
        switch self {
        case .current: return (AgentToolCall.Reference.current.rawValue, nil)
        case .request(let name, let parent), .named(let name, let parent):
            guard !name.isEmpty, AgentToolCall.Reference(rawValue: name) == nil else {
                throw ProposalFailure.localContext
            }
            return (name, parent.isEmpty ? nil : parent)
        case .previous: return (AgentToolCall.Reference.previous.rawValue, nil)
        default: throw ProposalFailure.localContext
        }
    }
}

@available(macOS 26.0, *)
@Generable
enum DeviceEdit {
    case method(value: String)
    case json(value: String)
    case text(value: String)
    case removeBody
    case setHeader(name: String, value: String)
    case removeHeader(name: String)
    case chooseTLSProfile
    case setTLSProfile(name: String)
    case removeTLSProfile
}

// Output-only translation. No fuzzy matching, clamping or fallback values.
// AgentConversation validates the complete translated proposal before use.
private struct WireAction: Encodable {
    let action: String
    var message: String?
    var purpose: String?
    var section: String?
    var page: Int?
    var topic: String?
    var handles: [String]?
    var tool: String?
    var target: String?
    var value: String?
    var operation: String?
    var source: String?
    var name: String?
    var collection: String?
    var count: Int?
    var concurrency: Int?
    var edit: WireEdit?
    var steps: [WireAction]?
}

private struct WireEdit: Encodable {
    let kind: String
    var name: String?
    var value: String?
}

@available(macOS 26.0, *)
extension DeviceProposal {
    func wireText() throws -> String {
        let wire: WireAction
        switch self {
        case .finish: wire = WireAction(action: "finish")
        case .offerPanel(let tool):
            wire = WireAction(action: "offer", tool: tool, target: "", value: "")
        case .acceptOffer: wire = WireAction(action: "acceptOffer")
        case .reviewPending: wire = WireAction(action: "reviewPending")
        case .answer(let message):
            wire = WireAction(action: "answer", message: message, purpose: "advice")
        case .unverifiedAnswer:
            wire = WireAction(action: "answer", message: "No action taken.", purpose: "outcome")
        case .outside: wire = WireAction(action: "outside")
        case .withdraw: wire = WireAction(action: "withdraw")
        case .resume: wire = WireAction(action: "resume")
        case .details(let read):
            wire = WireAction(action: "details", section: read.section, page: read.page)
        case .single(let step): wire = step.wire
        case .plan(let plan): wire = WireAction(action: "plan", steps: plan.steps.map(\.wire))
        }
        return String(decoding: try JSONEncoder().encode(wire), as: UTF8.self)
    }
}

@available(macOS 26.0, *)
private extension DeviceStep {
    var wire: WireAction {
        switch self {
        case .help(let topic): return WireAction(action: "help", topic: topic)
        case .evidence(let handles): return WireAction(action: "evidence", handles: handles)
        case .application(let tool, let target, let value, let collection):
            return WireAction(
                action: "application", tool: tool, target: target, value: value,
                collection: collection)
        case .run(let target): return target.workspace("run")
        case .explain(let target): return target.workspace("explain")
        case .results(let target): return target.workspace("results")
        case .load(let target, let count, let concurrency):
            var wire = target.workspace("load")
            wire.count = count
            wire.concurrency = concurrency
            return wire
        case .edit(let target, let edit):
            var wire = target.workspace("edit")
            wire.edit = edit.wire
            return wire
        }
    }
}

@available(macOS 26.0, *)
private extension DeviceTarget {
    func workspace(_ operation: String) -> WireAction {
        let source: String
        var name = ""
        var collection = ""
        switch self {
        case .current: source = "current"
        case .previous: source = "previous"
        case .attachment: source = "attachment"
        case .address: source = "address"
        case .allCollections: source = "allCollections"
        case .unspecified: source = "unspecified"
        case .request(let title, let parent):
            (source, name, collection) = ("request", title, parent)
        case .named(let title, let parent): (source, name, collection) = ("named", title, parent)
        case .collection(let title): (source, name) = ("collection", title)
        }
        return WireAction(
            action: "workspace", operation: operation, source: source, name: name,
            collection: collection)
    }
}

@available(macOS 26.0, *)
private extension DeviceEdit {
    var wire: WireEdit {
        switch self {
        case .method(let value): WireEdit(kind: "method", value: value)
        case .json(let value): WireEdit(kind: "json", value: value)
        case .text(let value): WireEdit(kind: "text", value: value)
        case .removeBody: WireEdit(kind: "removeBody")
        case .setHeader(let name, let value): WireEdit(kind: "setHeader", name: name, value: value)
        case .removeHeader(let name): WireEdit(kind: "removeHeader", name: name)
        case .chooseTLSProfile: WireEdit(kind: "chooseTLSProfile")
        case .setTLSProfile(let name): WireEdit(kind: "setTLSProfile", name: name)
        case .removeTLSProfile: WireEdit(kind: "removeTLSProfile")
        }
    }
}
