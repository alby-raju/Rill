import RillCore
import RillIntelligence
import XCTest

/// An adapter author needs only the public intelligence API. This fixture deliberately
/// imports neither the built-in providers nor a model SDK.
private actor ExampleAdapter: TaskProvider {
    nonisolated let profile: ModelProfile
    private let proposal: String
    private(set) var requests: [ModelInput] = []

    init(_ proposal: String, external: Bool) {
        self.proposal = proposal
        profile = ModelProfile(
            id: external ? "example.remote" : "example.local", schema: 1,
            locales: ["en"], inputBytes: 8192, locality: external ? .external : .onDevice,
            supportsCancellation: true, features: Set(ModelProfile.Feature.allCases))
    }

    func infer(_ input: ModelInput) async throws -> ModelOutput {
        try Task.checkCancellation()
        requests.append(input)
        return .complete(proposal)
    }
}

@MainActor final class ProviderParityTests: XCTestCase {
    private let features = Set(ModelProfile.Feature.allCases)

    func testPublicAdaptersShareTheSameProposalContractAndHostChecks() async throws {
        let turn = try AgentConversation(
            message: "Help with checks, open Settings, change this to POST and run it.",
            current: RequestDraft(),
            capabilities: [.init("openSettings", "Settings", effect: .navigate)])
        let steps = [
            #"{"action":"help","topic":"checks"}"#,
            #"{"action":"application","tool":"openSettings","target":"","value":""}"#,
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":{"kind":"method","value":"POST"}}"#,
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#,
        ]
        let plan = #"{"action":"plan","steps":[\#(steps.joined(separator: ","))]}"#
        let cases =
            steps + [
                plan, #"{"action":"answer","purpose":"advice","message":"Open the Checks tab."}"#,
                #"{"action":"workspace","operation":"results","source":"current","name":"","collection":""}"#,
            ]
        for wire in cases {
            let expected = try turn.interpret(wire)
            for external in [false, true] {
                let adapter = ExampleAdapter(wire, external: external)
                let selection = try ProviderSelection(
                    provider: adapter, locale: "en", enabled: features)
                let grant =
                    external ? DisclosureGrant(turn: turn.id, provider: adapter.profile.id) : nil
                let reply = try await TaskAgent().respond(
                    to: turn, using: selection, grant: grant, topics: ["checks"])
                XCTAssertEqual(reply, expected)
                let calls = await adapter.requests
                XCTAssertEqual(calls.count, 1)
                XCTAssertEqual(calls.first?.schema, 1)
                XCTAssertTrue(calls.first?.catalog.contains("openSettings") == true)
            }
        }
    }

    func testInventedVolumeAndWidenedTrafficCannotReachReview() async throws {
        var request = RequestDraft()
        request.name = "Survey"
        var workspace = Workspace()
        workspace.requests = [request]
        let turn = try AgentConversation(
            message: "Run Survey once.", current: request, workspace: workspace,
            task: TaskContext(discussed: .allCollections))
        let invented =
            #"{"action":"workspace","operation":"load","source":"request","name":"Survey","collection":"","count":500,"concurrency":10}"#
        let exact =
            #"{"action":"workspace","operation":"run","source":"request","name":"Survey","collection":""}"#
        for external in [false, true] {
            func respond(_ wire: String) async throws -> AgentReply {
                let adapter = ExampleAdapter(wire, external: external)
                return try await TaskAgent().respond(
                    to: turn,
                    using: ProviderSelection(provider: adapter, locale: "en", enabled: features),
                    grant: external
                        ? DisclosureGrant(turn: turn.id, provider: adapter.profile.id) : nil)
            }
            do {
                _ = try await respond(invented)
                XCTFail("An unsupported quantity must not create a review")
            } catch {
                XCTAssertEqual(error as? ProposalFailure, .response)
            }
            for source in ["allCollections", "previous"] {
                let wide =
                    #"{"action":"workspace","operation":"run","source":"\#(source)","name":"","collection":""}"#
                let result = try await respond(wide)
                XCTAssertEqual(result, .clarifySubject)
            }
            let result = try await respond(exact)
            XCTAssertEqual(result, try turn.interpret(exact))
        }
    }

    func testImplicitRunCannotIgnoreADifferentNamedTarget() async throws {
        var open = RequestDraft()
        open.name = "Order history"
        var named = RequestDraft()
        named.name = "Catalogue"
        let group = RequestCollection(name: "Wholesale")
        var workspace = Workspace()
        workspace.requests = [open, named]
        workspace.collections = [group]
        for external in [false, true] {
            for source in ["current", "previous"] {
                let wire =
                    #"{"action":"workspace","operation":"run","source":"\#(source)","name":"","collection":""}"#
                for title in [named.name, open.name, group.name] {
                    let turn = try AgentConversation(
                        message: "Run \(title.lowercased()) please.", current: open,
                        workspace: workspace,
                        task: TaskContext(discussed: .saved(.collection(group.id))))
                    let adapter = ExampleAdapter(wire, external: external)
                    let result = try await TaskAgent().respond(
                        to: turn,
                        using: ProviderSelection(
                            provider: adapter, locale: "en", enabled: features),
                        grant: external
                            ? DisclosureGrant(turn: turn.id, provider: adapter.profile.id) : nil)
                    let same = title == (source == "current" ? open.name : group.name)
                    XCTAssertEqual(result, same ? try turn.interpret(wire) : .clarifySubject)
                }
            }
        }
    }

    func testSwitchingProviderCannotTransferConsentOrExpandHostFeatures() async throws {
        let turn = try AgentConversation(message: "Run this request", current: RequestDraft())
        let wire =
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#
        let adapter = ExampleAdapter(wire, external: true)
        let restricted = try ProviderSelection(
            provider: adapter, locale: "en", enabled: features.subtracting([.traffic]))
        let otherGrant = DisclosureGrant(turn: turn.id, provider: "another.remote")
        let validGrant = DisclosureGrant(turn: turn.id, provider: adapter.profile.id)
        let trials: [(DisclosureGrant?, ProposalFailure, Int)] = [
            (nil, .disclosure, 0), (otherGrant, .disclosure, 0), (validGrant, .disabled, 1),
            (validGrant, .disclosure, 1),
        ]
        for (grant, failure, expectedCalls) in trials {
            do {
                _ = try await TaskAgent().respond(to: turn, using: restricted, grant: grant)
                XCTFail("A provider must never authorize its own traffic")
            } catch {
                XCTAssertEqual(error as? ProposalFailure, failure)
            }
            let calls = await adapter.requests
            XCTAssertEqual(calls.count, expectedCalls)
        }
    }
}
