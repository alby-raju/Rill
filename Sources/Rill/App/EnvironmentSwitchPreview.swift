#if DEBUG
    import Combine
    import RillCore
    import RillIntelligence
    import SwiftUI

    extension RillPreview {
        /// Exercise the editor and the local Ask Rill read handler against the same missing input.
        static func verifyEnvironmentSwitch(store: WorkbenchStore, window: NSWindow, target: UUID)
            async throws
        {
            let original = store.workspace
            guard checkingTools, !store.allowsLocalSpaces,
                let active = original.selectedEnvironmentID, active != target,
                let index = original.environments.firstIndex(where: { $0.id == active })
            else { throw fail("Expected isolated environments with a different active selection") }
            let editor = store.editor
            let response = store.response
            var started = false
            let observer = store.$running.sink { if $0 { started = true } }
            defer {
                observer.cancel()
                store.workspace = original
            }

            var sample = original
            var input = Field(name: "reviewToken", value: "synthetic-private-marker")
            input.isMasked = true
            sample.environments[index].variables.append(input)
            var profile = AuthenticationProfile()
            profile.credentialVariable = input.name
            sample.authProfiles = [profile]
            var request = RequestDraft()
            request.name = "Protected endpoint"
            request.url = "{{baseUrl}}/health"
            request.authProfileID = profile.id
            sample.requests.append(request)
            store.workspace = sample

            let turn = try AgentConversation(
                message: "Inspect Protected endpoint", capabilities: AgentApplication.capabilities)
            let reply = """
                {"action":"application","tool":"inspectRequest","target":"Protected endpoint","value":""}
                """
            guard case .application(let call) = try turn.interpret(reply) else {
                throw fail("Could not decode the local request inspection")
            }
            func check(_ id: UUID) throws {
                var expected = sample
                expected.selectedEnvironmentID = id
                let finding = id == active ? "variable configured" : "check the credential variable"
                guard let observation = try AgentApplication.observe(call, in: store),
                    observation.display.contains(finding),
                    !observation.display.contains(input.value)
                else { throw fail("Unexpected credential diagnosis") }
                let wire = String(
                    decoding: try JSONEncoder().encode(observation.result), as: UTF8.self)
                guard !wire.contains(input.value), !wire.contains(input.name),
                    !wire.contains(request.name), !started, store.response == response,
                    store.editor == editor, store.workspace == expected
                else { throw fail("Environment review changed unrelated state or disclosed data") }
            }
            func review(approve: Bool) async throws {
                try await click("environment.switch", in: window)
                for _ in 0..<40 {
                    if let sheet = window.attachedSheet,
                        find("environment.approve", in: sheet.contentView) != nil
                    {
                        let button = approve ? "environment.approve" : "environment.cancelSwitch"
                        try await click(button, in: sheet)
                        for _ in 0..<40 where window.attachedSheet != nil {
                            try await Task.sleep(for: .milliseconds(50))
                        }
                        guard window.attachedSheet == nil else { throw fail("Switch stayed open") }
                        return
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw fail("Environment impact did not become available")
            }
            let impact = try await ImpactChange.environment(target).summary(
                workspace: sample, editor: editor, historical: nil)
            guard impact.contains(request.name), impact.contains("missing or protected input"),
                !impact.contains(input.value)
            else { throw fail("Missing or unredacted switch warning") }
            try check(active)
            try await review(approve: false)
            try check(active)
            try await review(approve: true)
            try check(target)
            try await click("editable.row." + active.uuidString, in: window)
            try await review(approve: true)
            try check(active)
            try await click("editable.row." + target.uuidString, in: window)
            try await verifyDuplicate(store: store, window: window, sourceID: target)
            guard !started else { throw fail("Environment edit sent a request") }
            print(
                "RILL_ENVIRONMENT_SWITCH_OK cancel approve missing-credential recover redacted no-send"
            )
        }

        private static func verifyDuplicate(store: WorkbenchStore, window: NSWindow, sourceID: UUID)
            async throws
        {
            let before = store.workspace
            guard let source = before.environments.first(where: { $0.id == sourceID }),
                let parent = source.parentID
            else { throw fail("Expected a pinned source environment") }
            try await click("environment.actions", in: window)
            guard
                let panel = window.childWindows?.first(where: {
                    find("environment.duplicate", in: $0.contentView) != nil
                })
            else { throw fail("Duplicate environment action") }
            try await click("environment.duplicate", in: panel)
            for _ in 0..<40 where window.attachedSheet == nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard let form = window.attachedSheet else { throw fail("Duplicate environment form") }
            try await click("environment.create", in: form)
            for _ in 0..<40 where window.attachedSheet != nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            let sets = store.workspace.environments
            guard window.attachedSheet == nil, let copy = sets.last,
                sets.dropLast().elementsEqual(before.environments), copy.id != sourceID,
                store.workspace.selectedEnvironmentID == before.selectedEnvironmentID,
                copy.inheritance(in: sets) == .pinned(parent),
                Set(copy.variables.map(\.id)).isDisjoint(with: source.variables.map(\.id))
            else { throw fail("Duplicate lost its parent, reused IDs or changed the original") }
            let inherited = EnvironmentRows(copy, sets).inherited
            let fields = try EnvironmentResolver.resolve(copy.id, in: sets).variables
            guard
                inherited.contains(where: {
                    $0.source.id == parent && $0.field.name == "apiVersion"
                }),
                fields.contains(where: { $0.name == "apiVersion" && $0.value == "v1" }),
                fields.contains(where: { $0.name == "region" && $0.value == "test" }),
                fields.contains(where: { $0.name == "apiToken" && $0.isMasked == true })
            else { throw fail("Duplicate lost inherited, local or masked variables") }
            try await click("editable.row." + sourceID.uuidString, in: window)
            print("RILL_ENVIRONMENT_DUPLICATE_OK pinned resolved masked")
        }
    }
#endif
