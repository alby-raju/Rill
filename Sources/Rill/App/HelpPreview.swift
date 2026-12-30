#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        /// Exercise the real sheet in the disposable preview. Never follow a GitHub link or send chat.
        static func verifyHelp(in window: NSWindow, store: WorkbenchStore) async throws {
            let before = store.workspace
            func present(_ id: String) async throws -> NSWindow {
                store.openGuide(id)
                for _ in 0..<60 where window.attachedSheet == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                try await Task.sleep(for: .milliseconds(400))
                guard let sheet = window.attachedSheet,
                    find("help.article." + id, in: sheet.contentView) != nil
                else { throw fail("opening Help at " + id) }
                return sheet
            }

            // The article can be taller than the sheet on small displays.
            func reveal(_ name: String, in sheet: NSWindow) async throws {
                func marker(_ view: NSView) -> NSView? {
                    if view.identifier?.rawValue == name { return view }
                    for child in view.subviews {
                        if let hit = marker(child) { return hit }
                    }
                    return nil
                }
                guard let root = sheet.contentView, let target = marker(root) else {
                    throw fail("missing " + name)
                }
                target.scrollToVisible(target.bounds.insetBy(dx: 0, dy: -8))
                try await Task.sleep(for: .milliseconds(250))
                guard find(name, in: root) != nil else { throw fail("clipped " + name) }
            }

            let sheet = try await present("welcome")
            guard let search = find("help.search", in: sheet.contentView) else {
                throw fail("Help search")
            }
            try await selectorClick(
                at: search.convert(NSPoint(x: search.bounds.midX, y: search.bounds.midY), to: nil),
                in: sheet)
            try await Task.sleep(for: .milliseconds(230))
            guard let editor = sheet.firstResponder as? NSTextView, editor.isFieldEditor else {
                throw fail("Help search focus")
            }
            editor.insertText("Postman", replacementRange: editor.selectedRange())
            try await Task.sleep(for: .milliseconds(300))
            guard find("help.article.import", in: sheet.contentView) != nil,
                find("help.topic.import", in: sheet.contentView) != nil,
                let next = HelpGuide.bundled.section("import")?.related.first
            else { throw fail("Postman search result") }
            try await reveal("help.related." + next, in: sheet)
            try await click("help.related." + next, in: sheet)
            guard find("help.article." + next, in: sheet.contentView) != nil else {
                throw fail("related Help topic")
            }
            try await click("help.back", in: sheet)
            guard find("help.article.import", in: sheet.contentView) != nil else {
                throw fail("Help history")
            }
            try await click("help.clear", in: sheet)
            try await reveal("help.topic.mcp", in: sheet)
            try await click("help.topic.mcp", in: sheet)
            for client in ["mcp-bob", "mcp-desktop"] {
                try await reveal("help.related." + client, in: sheet)
                try await click("help.related." + client, in: sheet)
                try await reveal("help.config." + client, in: sheet)
                try await click("help.back", in: sheet)
                guard find("help.article.mcp", in: sheet.contentView) != nil else {
                    throw fail("MCP Help navigation")
                }
            }
            print("RILL_MCP_HELP_OK bob desktop")
            try await click("help.contact", in: sheet)
            for link in [
                "public.bug", "public.feature", "public.question", "public.contact", "private",
            ] {
                try await reveal("help." + link, in: sheet)
            }
            try await click("help.done", in: sheet)
            for _ in 0..<60 where window.attachedSheet != nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard window.attachedSheet == nil,
                let topic = HelpGuide.bundled.sections.first(where: { $0.prompt != nil }),
                let prompt = topic.prompt
            else { throw fail("Help dismissal or missing example") }
            let example = try await present(topic.id)
            try await reveal("help.ask", in: example)
            try await click("help.ask", in: example)
            // Sheet animation and the next main-actor turn can finish in either order.
            for _ in 0..<60 {
                if window.attachedSheet == nil && store.agentChatVisible { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard window.attachedSheet == nil else { throw fail("Help did not dismiss") }
            guard store.agentChatVisible, store.agentChat.prompt == prompt else {
                throw fail("Help did not open the suggested draft")
            }
            guard store.agentChat.messages.isEmpty, !store.agentChat.locked,
                store.workspace == before
            else { throw fail("Help sent a message or changed the workspace") }
            store.closeAgentChat()
            _ = try await present("welcome")
            print("RILL_HELP_OK Postman related back contact draft")
        }
    }
#endif
