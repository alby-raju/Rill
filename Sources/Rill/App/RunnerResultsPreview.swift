#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static func verifyResults(_ state: String, store: WorkbenchStore, window: NSWindow)
            async throws
        {
            guard capturing, !store.allowsLocalSpaces, preferences !== UserDefaults.standard else {
                throw fail("runner results require an isolated workspace")
            }
            openAgentSample(in: store)
            let server = MockServer()
            defer { Task { await server.stop() } }
            try await connectCollectionFixture(store, server: server, payments: true)
            guard store.workspace.requests.allSatisfy({ URL(string: $0.url)?.host == "127.0.0.1" })
            else { throw fail("non-loopback preview target") }
            if state == "runner-results" {
                // A failed check despite a successful HTTP response, followed by an unrun step.
                store.workspace.requests[1].expectedStatus = "201"
            }
            if state == "matrix-results" {
                store.workspace.environments.append(RillCore.Environment(name: "Development"))
            }
            store.workspace.selectedEnvironmentID = store.workspace.environments.first?.id
            store.selection = store.workspace.requests.first?.id
            store.showRunner = true
            try await Task.sleep(for: .milliseconds(600))
            guard let sheet = window.attachedSheet else { throw fail("missing runner") }
            let size = sheet.frame.size
            let marker: String
            switch state {
            case "load-results":
                marker = "runner.load.results"
                try await click("tab.Load test", in: sheet)
                try await click("picker.Request", in: sheet)
                let list = try dropdown("Request", in: sheet)
                try await click("choice.List customers", in: list)
            case "matrix-results":
                marker = "runner.matrix.results"
                try await click("tab.Environment matrix", in: sheet)
                try await click("runner.environment.Development", in: sheet)
            default: marker = "runner.results"
            }
            try await click("runner.run", in: sheet)
            for _ in 0..<80 where find(marker, in: sheet.contentView) == nil {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard find(marker, in: sheet.contentView) != nil,
                find("runner.export", in: sheet.contentView) != nil,
                find("runner.previous", in: sheet.contentView) == nil,
                sheet.frame.size == size
            else { throw fail("results or export unavailable, or runner size changed") }
            let count = await server.requestCount()
            switch state {
            case "runner-results":
                guard count == 2, store.lastCollectionRun?.evidence.attempts.last?.state == .notRun
                else { throw fail("stop on failure did not leave one step unrun") }
                try await click("runner.failures", in: sheet)
                try await click("runner.step", in: sheet)
                guard find("runner.details", in: sheet.contentView) != nil else {
                    throw fail("expand failed attempt")
                }
                try await click("runner.failures", in: sheet)
            case "runner-previous":
                guard let recorded = store.lastCollectionRun, count == 3,
                    recorded.evidence.attempts.count == 3
                else { throw fail("previous run recording") }
                store.showRunner = false
                try await Task.sleep(for: .milliseconds(450))
                store.showRunner = true
                try await Task.sleep(for: .milliseconds(650))
                guard let reopened = window.attachedSheet, reopened.frame.size == size,
                    find("runner.previous", in: reopened.contentView) != nil,
                    find("runner.export", in: reopened.contentView) == nil,
                    store.lastCollectionRun?.evidence.runID == recorded.evidence.runID
                else { throw fail("earlier run mislabeled or still exportable") }
                try await click("runner.step", in: reopened)
                guard find("runner.details", in: reopened.contentView) != nil else {
                    throw fail("expand previous attempt")
                }
                try await click("runner.step", in: reopened)
            case "matrix-results":
                guard count == 6 else { throw fail("expected two environments") }
            case "load-results":
                guard count == 10 else { throw fail("expected ten samples") }
            default: throw fail("unknown results preview")
            }
            guard count == (await server.requestCount()) else {
                throw fail("inspection resent request")
            }
            print("RILL_RESULTS_OK \(state) requests=\(count)")
        }
    }
#endif
