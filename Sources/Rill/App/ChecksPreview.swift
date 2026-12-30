#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static func verifyResponseSpacing(
            in window: NSWindow, store: WorkbenchStore, showRequest: Bool
        ) async throws {
            guard capturing, !store.allowsLocalSpaces, let id = store.selected?.id else {
                throw fail("spacing checks require an isolated workspace")
            }
            // A live reply includes the Attempt disclosure that is omitted from saved history.
            let server = MockServer()
            defer { Task { await server.stop() } }
            var route = MockRoute()
            route.path = "/health"
            route.body = #"{"status":"ok","message":"Hello from Rill!"}"#
            let base = try await server.start(routes: [route])
            guard base.host == "127.0.0.1" else { throw fail("non-loopback spacing fixture") }
            var request = RequestDraft()
            request.id = id
            request.name = "Local health check"
            request.url = base.appendingPathComponent("health").absoluteString
            func frame(_ name: String) throws -> NSRect {
                guard let item = find(name, in: window.contentView) else {
                    throw fail("missing response control \(name)")
                }
                return item.convert(item.bounds, to: nil)
            }
            func checkGap(_ top: String, _ bottom: String, tab: String) throws {
                let gap = try frame(top).minY - frame(bottom).maxY
                guard gap >= RillSpacing.controls - 1 else {
                    throw fail("\(tab) gap between \(top) and \(bottom) was \(gap)")
                }
            }
            for expected in ["200", "201", ""] {
                request.expectedStatus = expected
                store.update(request)
                guard store.selected == request, !store.running else {
                    throw fail("spacing target")
                }
                let previousID = store.response?.id
                store.send()
                for _ in 0..<100 where store.running {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard !store.running, let reply = store.response, reply.id != previousID,
                    reply.requestID == id, reply.status == 200, reply.evidence != nil,
                    reply.checks.map(\.passed) == (expected.isEmpty ? [] : [expected == "200"])
                else { throw fail("missing response or check evidence for \(expected)") }
                try await Task.sleep(for: .milliseconds(180))
                for tab in ["Body", "Headers", "Request", "Timeline", "Checks"] {
                    responseSections.send(tab)
                    try await Task.sleep(for: .milliseconds(180))
                    window.contentView?.layoutSubtreeIfNeeded()
                    try checkGap("response.tabs", "response.zoom.reset", tab: tab)
                    if tab == "Checks", expected.isEmpty {
                        try checkGap("response.evidence", "response.noChecks", tab: tab)
                    }
                }
            }
            if showRequest {
                responseSections.send("Request")
                try await Task.sleep(for: .milliseconds(200))
            }
            print("RILL_RESPONSE_SPACING_OK sections=5 outcomes=3")
        }

        /// Drive the same editors and masked preview as the workbench with disposable data.
        static func verifyChecksAndPreview(in window: NSWindow, store: WorkbenchStore) async throws
        {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(400))
            var parent = find("checks.expand", in: window.contentView)?.superview
            while let view = parent, !(view is NSSplitView) { parent = view.superview }
            guard let split = parent as? NSSplitView else { throw fail("missing workbench split") }
            let extent = split.isVertical ? split.bounds.width : split.bounds.height
            let available = extent - split.dividerThickness
            let minimum: CGFloat = split.isVertical ? 350 : 180
            split.setPosition(available - minimum, ofDividerAt: 0)
            try await Task.sleep(for: .milliseconds(200))
            for name in [
                "checks.status", "checks.timeout", "checks.match", "checks.expand",
                "preview.header.0", "preview.header.1", "preview.header.2", "preview.expand",
                "preview.notice",
            ] {
                guard let marker = find(name, in: window.contentView),
                    marker.visibleRect.contains(marker.bounds.insetBy(dx: 1, dy: 1)),
                    marker.enclosingScrollView == nil
                else { throw fail("not visible without scrolling: \(name)") }
            }
            split.setPosition(available / 2, ofDividerAt: 0)
            try await Task.sleep(for: .milliseconds(200))
            try await click("checks.expand", in: window)
            guard let editor = window.attachedSheet else { throw fail("missing checks sheet") }
            try await Task.sleep(for: .milliseconds(150))
            func multilineEditor(_ root: NSView) -> NSTextView? {
                if let text = root as? NSTextView, text.isEditable, !text.isFieldEditor {
                    return text
                }
                for view in root.subviews {
                    if let text = multilineEditor(view) { return text }
                }
                return nil
            }
            guard let root = editor.contentView, let match = multilineEditor(root),
                editor.makeFirstResponder(match)
            else {
                throw fail("missing multiline match editor")
            }
            let sample = "Customer ID\nEmail address"
            match.insertText(sample, replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(100))
            let size = match.font?.pointSize
            try await click("payload.zoom.in", in: editor)
            guard let size, let larger = match.font?.pointSize, larger > size,
                multilineEditor(root) === match, match.string == sample
            else { throw fail("zoom in multiline match editor") }
            try await click("payload.zoom.reset", in: editor)
            guard match.font?.pointSize == size, match.string == sample else {
                throw fail("reset multiline match zoom")
            }
            try await click("checks.close", in: editor)
            guard window.attachedSheet == nil, var request = store.selected,
                request.bodyContains == sample
            else { throw fail("expanded match did not reach the draft") }

            let original = request
            request.headers += (0..<40).map { Field(name: "X-Example-\($0)", value: "test") }
            store.update(request)
            try await Task.sleep(for: .milliseconds(450))
            guard find("preview.header.40", in: window.contentView) == nil else {
                throw fail("overflowing inline preview")
            }
            try await click("preview.expand", in: window)
            guard let sheet = window.attachedSheet,
                find("preview.expanded", in: sheet.contentView) != nil,
                find("preview.detail.0", in: sheet.contentView) != nil
            else { throw fail("missing expanded summary") }
            try await click("preview.close", in: sheet)
            guard window.attachedSheet == nil, store.selected == request else {
                throw fail("expanded preview changed the draft")
            }
            store.update(original)
            try await Task.sleep(for: .milliseconds(400))
            print("RILL_CHECKS_PREVIEW_OK headers=3 expanded=43")
        }
    }
#endif
