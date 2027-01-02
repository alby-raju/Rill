#if DEBUG
    import Combine
    import RillCore
    import SwiftUI

    /// Stand in for a button exposed by navigating away from a Library row.
    private final class ClickTarget: NSView {
        var hits = 0
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { hits += 1 }
        override func mouseUp(with event: NSEvent) { hits += 1 }
    }

    extension RillPreview {
        /// These are per-process counters. They cannot measure display, system
        /// or battery drain and are never collected outside a synthetic preview.
        private static func powerCounters() throws -> rusage_info_v6 {
            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
                }
            }
            guard status == 0 else { throw fail("process counters") }
            return usage
        }

        private static func reportPower(_ stage: String, since start: rusage_info_v6) throws {
            let end = try powerCounters()
            print(
                "RILL_POWER", stage, "interrupts",
                end.ri_interrupt_wkups - start.ri_interrupt_wkups,
                "idleWakeups", end.ri_pkg_idle_wkups - start.ri_pkg_idle_wkups,
                "energyNJ", end.ri_energy_nj - start.ri_energy_nj)
        }

        static func measureHiddenMotion(in window: NSWindow, store: WorkbenchStore) async throws {
            guard let id = store.workspace.requests.first?.id else { throw fail("hidden fixture") }
            store.selection = id
            try await Task.sleep(for: .seconds(1))
            window.orderOut(nil)
            defer { window.orderFront(nil) }
            try await Task.sleep(for: .seconds(8))
            guard !window.isVisible, !store.running else { throw fail("visible hidden fixture") }
            var interrupted = false
            let visibility = NotificationCenter.default.publisher(
                for: NSWindow.didChangeOcclusionStateNotification, object: window
            ).sink { _ in interrupted = true }
            defer { visibility.cancel() }
            let counters = try powerCounters()
            let start = ProcessInfo.processInfo.systemUptime
            let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            try await Task.sleep(for: .seconds(5))
            let used = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            guard !interrupted, !window.isVisible, !store.running, store.selection == id else {
                throw fail("hidden fixture interrupted")
            }
            try reportPower("hidden", since: counters)
            print(
                "RILL_IDLE hidden cpuPercent", Double(used) / 1e7 / elapsed,
                "seconds", elapsed, "lowPower", ProcessInfo.processInfo.isLowPowerModeEnabled)
        }

        // Keep short process CPU samples separate from battery and release measurements.
        static func measureIdleMotion(in window: NSWindow, store: WorkbenchStore) async throws {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            guard let request = store.workspace.requests.first, let tab = store.selection,
                store.editor.collectionTab(tab, in: store.workspace)?.id == request.collectionID
            else { throw fail("idle collection fixture") }
            for screen in ["editor", "collection"] {
                store.selection = screen == "editor" ? request.id : tab
                // Let the new editor finish taking focus before settling the window.
                try await Task.sleep(for: .milliseconds(350))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                for _ in 0..<20 where !window.isKeyWindow || !NSApp.isActive {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard window.isKeyWindow, NSApp.isActive else {
                    throw fail("inactive idle fixture")
                }
                var interrupted = false
                let focus = NotificationCenter.default.publisher(
                    for: NSWindow.didResignKeyNotification, object: window
                ).sink { _ in interrupted = true }
                defer { focus.cancel() }
                try await Task.sleep(for: .seconds(8))
                guard !interrupted else { throw fail("lost focus while settling") }
                let start = ProcessInfo.processInfo.systemUptime
                let counters = try powerCounters()
                let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                try await Task.sleep(for: .seconds(5))
                let used = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                guard !interrupted, window.isKeyWindow, NSApp.isActive, !store.running,
                    store.selection == (screen == "editor" ? request.id : tab)
                else { throw fail("idle fixture interrupted") }
                try reportPower(screen, since: counters)
                print(
                    "RILL_IDLE", screen, "cpuPercent", Double(used) / 1e7 / elapsed,
                    "seconds", elapsed, "lowPower", ProcessInfo.processInfo.isLowPowerModeEnabled)
            }

            // Include real tab layout and the settling animations in the same
            // interval, with a fixed number of interactions and no network calls.
            let pair = Array(store.workspace.requests.prefix(2))
            guard pair.count == 2 else { throw fail("activity fixture") }
            let start = try powerCounters()
            let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            let began = ProcessInfo.processInfo.systemUptime
            for index in 0..<20 {
                let next = pair[index % pair.count]
                store.selection = next.id
                try await Task.sleep(for: .milliseconds(350))
                guard window.isKeyWindow, NSApp.isActive, store.selected == next,
                    findURL(in: window.contentView)?.stringValue == next.url, !store.running
                else { throw fail("active tab fixture interrupted") }
            }
            try reportPower("20-switches", since: start)
            print(
                "RILL_ACTIVE", ProcessInfo.processInfo.systemUptime - began, "seconds",
                "cpuMS", Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1e6)
        }

        static func verifyLibrary(in window: NSWindow, store: WorkbenchStore) async throws {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            guard let library = store.editor.spaceTabID, store.selection == library,
                let collection = store.workspace.collections.first
            else { throw fail("missing Library") }
            let saved = store.workspace.requests
            let chat = store.agentChat
            let row = "library.collection." + collection.id.uuidString
            for name in ["library.ask", "library.explore", "library.load", row] {
                guard let action = find(name, in: window.contentView),
                    action.visibleRect.contains(action.bounds.insetBy(dx: 1, dy: 1))
                else { throw fail("Library clipped " + name) }
            }
            for (name, draft, expected) in [
                ("library.ask", "", ""),
                ("library.explore", "", "What can you do?"),
                ("library.load", "", "Load test 20 requests with concurrency 2"),
                ("library.load", "Keep my draft", "Keep my draft"),
            ] {
                chat.prompt = draft
                try await click(name, in: window)
                guard store.agentChatVisible, chat.prompt == expected, chat.messages.isEmpty,
                    !chat.locked, !store.running, store.selection == library
                else { throw fail("unexpected Library chat state for " + name) }
                store.closeAgentChat()
                try await Task.sleep(for: .milliseconds(300))
            }
            chat.prompt = ""
            func checkMenu(_ name: String) async throws {
                let selection = store.selection
                try await click(name, in: window)
                guard store.selection == selection,
                    let panel = window.childWindows?.first(where: {
                        $0.isVisible && find("actions", in: $0.contentView) != nil
                    })
                else { throw fail("row actions " + name) }
                try await key("\u{1b}", 53, in: panel)
                try await Task.sleep(for: .milliseconds(280))
            }
            let drafts = store.editor.drafts
            func navigate(_ point: NSPoint, from selection: UUID, kind: String) async throws {
                try await clickRow(at: point, in: window, from: selection, kind: kind, store: store)
                guard let root = window.contentView else { throw fail("missing click target") }
                let target = ClickTarget(frame: root.bounds)
                root.addSubview(target, positioned: .above, relativeTo: nil)
                defer { target.removeFromSuperview() }
                try await selectorClick(at: point, in: window, count: 2)
                guard target.hits == 0 else { throw fail("double-click fell through " + kind) }
                try await selectorClick(at: point, in: window)
                guard target.hits == 2 else {
                    throw fail("independent click on \(kind) received \(target.hits) events")
                }
                guard let opened = store.selection,
                    store.editor.openTabs.filter({ $0 == opened }).count == 1,
                    store.editor.drafts == drafts, store.workspace.requests == saved,
                    !store.running,
                    store.workspace.collections == [collection]
                else { throw fail("unexpected edit on " + kind) }
            }
            try await checkMenu("row.settings")
            guard let group = find(row, in: window.contentView) else {
                throw fail("missing Library collection")
            }
            let label = NSPoint(x: 64, y: group.bounds.midY)
            try await navigate(group.convert(label, to: nil), from: library, kind: "collection")
            let folder = "collection." + collection.name
            guard let tab = store.selection,
                store.editor.collectionTab(tab, in: store.workspace)?.id == collection.id,
                nativeSelection(find(folder, in: window.contentView))
            else { throw fail("open Library collection and select its sidebar row") }
            try await checkMenu("row.actions")
            guard let request = saved.first(where: { $0.collectionID == collection.id })
            else { throw fail("missing request") }
            let requestRow = "collection.item." + request.id.uuidString
            guard let item = find(requestRow, in: window.contentView)
            else { throw fail("missing request row") }
            let edge = NSPoint(x: item.bounds.midX, y: item.bounds.minY + 4)
            try await navigate(item.convert(edge, to: nil), from: tab, kind: "request")
            guard store.selected?.id == request.id, !store.agentChatVisible,
                find(folder, in: window.contentView)?.selected == false,
                nativeSelection(find("sidebar." + request.id.uuidString, in: window.contentView))
            else { throw fail("open request from row padding and move sidebar selection") }
            store.closeTab(request.id)
            try await Task.sleep(for: .milliseconds(300))
            guard store.selection == tab else { throw fail("return to collection") }
            store.closeTab(tab)
            try await Task.sleep(for: .milliseconds(300))
            guard store.selection == library, store.workspace.requests == saved,
                find("library.ask", in: window.contentView) != nil
            else { throw fail("return from Library collection") }
            guard let unfiled = saved.first(where: { $0.collectionID == nil }),
                let loose = find("collection.item." + unfiled.id.uuidString, in: window.contentView)
            else { throw fail("missing unfiled row") }
            try await navigate(
                loose.convert(NSPoint(x: 64, y: loose.bounds.midY), to: nil),
                from: library, kind: "unfiled")
            guard store.selection == unfiled.id else { throw fail("open unfiled request") }
            store.closeTab(unfiled.id)
            try await Task.sleep(for: .milliseconds(300))
            try await click("chat.test", in: window)
            try await settleChat(chat)
            guard store.agentChatVisible, chat.prompt.isEmpty,
                chat.plan != nil || chat.pending != nil,
                store.selected?.id == saved.first(where: { $0.collectionID == nil })?.id,
                let id = store.selection, !store.running
            else { throw fail("unfiled request action") }
            store.closeAgentChat()
            chat.reset()
            store.closeTab(id)
            try await Task.sleep(for: .milliseconds(300))
            guard store.selection == library else { throw fail("return from unfiled request") }
            store.search = "missing"
            guard store.sidebar.groups.isEmpty, store.library.groups[collection.id]?.count == 2
            else { throw fail("sidebar filter changed Library membership") }
            store.workspace.requests[0].collectionID = nil
            store.search = ""
            guard store.library.groups[collection.id]?.count == 1,
                store.sidebar.groups[nil]?.count == 2
            else { throw fail("stale membership after request move") }
            store.workspace.requests = saved
            print(
                "RILL_LIBRARY_OK ask prompts draft collection menus row-padding unfiled double-click membership"
            )
        }

        private static func nativeSelection(_ marker: ControlProbe.Marker?) -> Bool {
            guard let marker, marker.selected else { return false }
            var parent = marker.superview
            while let current = parent {
                if let table = current as? NSTableView {
                    let row = table.row(for: marker)
                    return row >= 0 && table.selectedRowIndexes == IndexSet(integer: row)
                }
                parent = current.superview
            }
            return false
        }

        static var sidebarRowsBuilt = 0

        private static func clickRow(
            at point: NSPoint, in window: NSWindow, from selection: UUID, kind: String,
            store: WorkbenchStore
        ) async throws {
            let start = ProcessInfo.processInfo.systemUptime
            var elapsed: TimeInterval?
            let observer = store.$selection.dropFirst().sink { value in
                if value != selection, elapsed == nil {
                    elapsed = ProcessInfo.processInfo.systemUptime - start
                }
            }
            defer { observer.cancel() }
            try postSelectorClick(at: point, in: window)
            while elapsed == nil && ProcessInfo.processInfo.systemUptime - start < 0.2 {
                try await Task.sleep(for: .milliseconds(1))
            }
            guard let elapsed else { throw fail("no selection on " + kind) }
            guard elapsed < 0.2 else { throw fail("first click on \(kind) took \(elapsed) s") }
            print("RILL_OPEN", kind, elapsed * 1000, "ms", "interval", NSEvent.doubleClickInterval)
            let control = kind == "collection" ? "collection.filter" : "request.send"
            while find(control, in: window.contentView) == nil {
                guard ProcessInfo.processInfo.systemUptime - start < 3 else {
                    throw fail("missing " + control)
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            print(
                "RILL_CONTROL_READY", kind, (ProcessInfo.processInfo.systemUptime - start) * 1000,
                "ms")
        }

        static func openScaledLibrary(in store: WorkbenchStore, size: Int) {
            let sizes = [50: 1, 600: 6, 5000: 20, 10000: 30]
            guard let count = sizes[size] else { return }
            let groups = (0..<count).map { RequestCollection(name: "Collection " + String($0)) }
            store.workspace.collections = groups
            // Put the first visible collection last in storage to exercise a deep lookup.
            store.workspace.requests = (0..<size).map { index in
                let group = groups[count - 1 - index * count / size]
                var request = RequestDraft(collectionID: group.id)
                request.name = "Request " + String(index)
                request.url = "https://api.example.test/sample/" + String(index)
                request.bodyMode = .text
                request.body = "Record " + String(index)
                return request
            }
            store.selection = nil
            store.editor = EditorSessionState()
            store.openSpaceTab()
        }

        private static func findSplit(in root: NSView?) -> NSSplitView? {
            if let split = root as? NSSplitView, split.identifier?.rawValue == "rill.request.split"
            {
                return split
            }
            for view in root?.subviews ?? [] {
                if let split = findSplit(in: view) { return split }
            }
            return nil
        }

        private static func findURL(in root: NSView?) -> NSTextField? {
            if let field = root as? NSTextField, field.accessibilityLabel() == "Request URL" {
                return field
            }
            for view in root?.subviews ?? [] {
                if let field = findURL(in: view) { return field }
            }
            return nil
        }

        static func verifyScaledLibrary(in window: NSWindow, store: WorkbenchStore) async throws {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(350))
            guard let group = store.workspace.collections.first,
                let request = store.workspace.requests.first(where: { $0.collectionID == group.id }
                ),
                let library = store.editor.spaceTabID,
                let row = find("library.collection." + group.id.uuidString, in: window.contentView)
            else { throw fail("missing scaled Library") }
            let initialRows = sidebarRowsBuilt
            try await clickRow(
                at: row.convert(NSPoint(x: 64, y: row.bounds.midY), to: nil),
                in: window, from: library, kind: "collection", store: store)
            guard let tab = store.selection,
                store.editor.collectionTab(tab, in: store.workspace)?.id == group.id,
                let member = find(
                    "collection.item." + request.id.uuidString, in: window.contentView)
            else { throw fail("wrong scaled collection") }
            let start = ProcessInfo.processInfo.systemUptime
            try await clickRow(
                at: member.convert(NSPoint(x: 120, y: member.bounds.midY), to: nil),
                in: window, from: tab, kind: "request", store: store)
            guard store.selected == request, !store.running else {
                throw fail("wrong scaled request")
            }
            try sendKey("l", 37, in: window, throughApplication: true, modifiers: .command)
            while (window.firstResponder as? NSTextView)?.string != request.url,
                ProcessInfo.processInfo.systemUptime - start < 3
            {
                try await Task.sleep(for: .milliseconds(2))
            }
            guard let address = window.firstResponder as? NSTextView, address.isFieldEditor,
                address.string == request.url
            else { throw fail("scaled URL field") }
            let focused = ProcessInfo.processInfo.systemUptime
            print("RILL_URL_READY", (focused - start) * 1000, "ms")
            address.insertText(
                "x", replacementRange: NSRange(location: address.string.utf16.count, length: 0))
            while store.selected?.url != request.url + "x",
                ProcessInfo.processInfo.systemUptime - focused < 2
            {
                try await Task.sleep(for: .milliseconds(2))
            }
            print("RILL_FIRST_EDIT", (ProcessInfo.processInfo.systemUptime - focused) * 1000, "ms")
            while find("request.composer", in: window.contentView) == nil {
                guard ProcessInfo.processInfo.systemUptime - start < 3 else {
                    throw fail("missing request sections")
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            print("RILL_EDITOR_READY", (ProcessInfo.processInfo.systemUptime - start) * 1000, "ms")
            try await Task.sleep(for: .milliseconds(100))
            let built = sidebarRowsBuilt - initialRows
            print("RILL_SIDEBAR_ROW_BUILDS", built)
            guard built < 500 else {
                throw fail("rebuilt offscreen rows during navigation and editing")
            }
            guard let updated = store.selected, updated.id == request.id,
                updated.url == request.url + "x",
                updated.body == request.body, !store.running,
                store.workspace.requests.first(where: { $0.id == request.id }) == updated,
                store.library.groups[group.id]?.first == updated,
                store.sidebar.request(request.id) == updated
            else { throw fail("first key in scaled editor") }
            // A URL edit can add or remove a search result without changing membership.
            guard let split = findSplit(in: window.contentView) else { throw fail("split missing") }
            let next = store.workspace.requests[1]
            for target in [next, updated, next, updated] {
                let began = ProcessInfo.processInfo.systemUptime
                store.selection = target.id
                await Task.yield()
                window.contentView?.layoutSubtreeIfNeeded()
                guard store.selected == target, findSplit(in: window.contentView) === split,
                    let url = findURL(in: window.contentView), url.stringValue == target.url,
                    store.request(request.id)?.body == request.body, !store.running
                else { throw fail("tab switch changed or displayed the wrong draft") }
                print(
                    "RILL_SWITCH_LAYOUT", (ProcessInfo.processInfo.systemUptime - began) * 1000,
                    "ms")
            }
            store.search = updated.url
            guard store.sidebar.request(updated.id) == updated else {
                throw fail("edited URL lookup")
            }
            store.update(request)
            guard store.sidebar.request(request.id) == nil,
                store.library.request(request.id) == request,
                store.selected == request
            else { throw fail("stale URL search after edit") }
            store.search = ""
            print(
                "RILL_LIBRARY_SCALE_OK", store.workspace.requests.count, "requests",
                store.workspace.collections.count, "collections")
        }
    }
#endif
