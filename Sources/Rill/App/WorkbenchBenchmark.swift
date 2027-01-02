import AppKit
import RillCore

/// The installed application exercises the production views with in-memory fixtures.
extension InstallationCheck {
    struct Sample: Encodable {
        let operation: String
        let round: Int
        let modelSeconds: Double
        let seconds: Double
        let mainThreadSeconds: Double
        let peakRSSBytes: Int
    }

    static func checkWorkbench(in window: NSWindow, store: WorkbenchStore, ready: Date) async throws
    {
        guard let view = window.contentView else { throw CocoaError(.coderInvalidValue) }
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        print(
            "RILL_BENCHMARK_WINDOW \(ready.timeIntervalSince1970) \(size.width) \(size.height)"
        )
        var workspace = Workspace()
        workspace.requests = (0..<600).map { index in
            var request = RequestDraft()
            request.name = String(format: "Synthetic request %05d", index)
            request.method = .POST
            request.url = "http://127.0.0.1:1/synthetic/\(index)"
            request.bodyMode = .text
            request.body =
                "{\"index\":\(index),\"value\":\"" + String(repeating: "a", count: 1024) + "\"}"
            request.foreignScripts = [
                ForeignScriptSource(
                    origin: "Postman", stage: "test",
                    source: "pm.test('status', () => { pm.response.to.have.status(200); });")
            ]
            return request
        }
        try store.beginInstallationFixture(workspace)
        let requests = workspace.requests.suffix(100)
        let ids = requests.map(\.id)
        func edgeTabIsVisible(_ root: NSView, first: Bool) -> Bool {
            if let menu = root as? RequestTabMenu.MenuView, let config = menu.configuration,
                !menu.visibleRect.isEmpty, first ? !config.hasLeft : !config.hasRight
            {
                return true
            }
            return root.subviews.contains { edgeTabIsVisible($0, first: first) }
        }
        var samples: [Sample] = []
        try await Task.sleep(for: .milliseconds(200))
        view.layoutSubtreeIfNeeded()

        // The first pass uses a new process. Subsequent passes reuse the window
        // and exercise cached framework state with the same request shapes.
        for round in 0..<4 {
            func measure(_ operation: String, action: () throws -> Void, check: () -> Bool)
                async throws
            {
                let start = ProcessInfo.processInfo.systemUptime
                let threadStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                try action()
                let model = ProcessInfo.processInfo.systemUptime - start
                await Task.yield()
                view.layoutSubtreeIfNeeded()
                // Include mounting both hosts in the layout measurement. A fast
                // address bar alone is not evidence that the panes are ready.
                if operation == "editorOpen" {
                    await withCheckedContinuation { continuation in
                        DispatchQueue.main.async { continuation.resume() }
                    }
                    view.layoutSubtreeIfNeeded()
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - threadStart
                var usage = rusage()
                guard getrusage(RUSAGE_SELF, &usage) == 0, usage.ru_maxrss > 0 else {
                    throw CocoaError(.coderInvalidValue)
                }
                samples.append(
                    Sample(
                        operation: operation, round: round, modelSeconds: model,
                        seconds: elapsed, mainThreadSeconds: Double(cpu) / 1e9,
                        peakRSSBytes: usage.ru_maxrss))
                try await Task.sleep(for: .milliseconds(100))
                guard check(), store.error == nil else {
                    fputs("Benchmark state mismatch after \(operation)\n", stderr)
                    throw CocoaError(.coderInvalidValue)
                }
            }
            try await measure("editorOpen") {
                store.selection = ids[0]
            } check: {
                store.editor.openTabs == [ids[0]]
                    && store.selected?.body == requests.first?.body
            }
            try await measure("search") {
                store.search = "00599"
                _ = store.sidebarGroups
            } check: {
                store.sidebarGroups[nil]?.map(\.id) == [ids[99]]
            }
            try await measure("searchClear") {
                store.search = ""
                _ = store.sidebarGroups
            } check: {
                store.sidebarGroups[nil]?.count == 600
            }
            try await measure("open100Tabs") {
                var editor = store.editor
                for id in ids.dropFirst() { try editor.open(id) }
                store.editor = editor
                store.selection = editor.activeID
            } check: {
                store.editor.openTabs == ids && store.selection == ids[99]
                    && edgeTabIsVisible(view, first: false)
            }
            try await measure("cycle100Tabs") {
                store.cycleTab(1)
            } check: {
                store.selected?.id == ids[0] && store.editor.openTabs == ids
                    && edgeTabIsVisible(view, first: true)
            }
            try await measure("close100Tabs") {
                store.closeTabs(.all)
            } check: {
                store.selection == nil && store.editor.openTabs.isEmpty
                    && store.workspace.requests.count == 600
            }
        }
        let data = try JSONEncoder().encode(samples)
        print("RILL_BENCHMARK_OK " + String(decoding: data, as: UTF8.self))
    }
}
