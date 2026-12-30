#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static func verifyDiscovery(store: WorkbenchStore, window: NSWindow) async throws {
            let key = ExplanationShortcut.learnedKey
            let draft = store.selected
            try await click("explain.shortcut", in: window)
            guard
                let glossary = window.childWindows?.first(where: {
                    $0.isVisible && find("terms.search", in: $0.contentView) != nil
                })
            else { throw fail("status hint did not open the glossary") }
            try await click("terms.close", in: glossary)
            try await click("explain.shortcut.dismiss", in: window)
            guard preferences.bool(forKey: key),
                find("explain.shortcut", in: window.contentView) == nil
            else { throw fail("shortcut dismissal") }

            // These preferences belong only to the synthetic test window.
            preferences.removeObject(forKey: key)
            try await Task.sleep(for: .milliseconds(250))
            guard find("explain.shortcut", in: window.contentView) != nil
            else { throw fail("first use shortcut") }
            store.showToolBrowser = true
            try await Task.sleep(for: .milliseconds(600))
            guard let tools = window.attachedSheet else { throw fail("missing tool browser") }
            let size = tools.frame.size
            try await click("explain.Environments", in: tools, modifiers: .option)
            guard
                tools.childWindows?.contains(where: {
                    $0.isVisible && find("definition.Environments", in: $0.contentView) != nil
                }) == true, window.attachedSheet === tools, tools.frame.size == size,
                store.showToolBrowser, !store.showEnvironments, store.selected == draft,
                !store.running, preferences.bool(forKey: key),
                find("explain.shortcut", in: window.contentView) == nil
            else { throw fail("tool explanation, discovery or unintended navigation") }
            print("RILL_DISCOVERY_OK glossary=1 dismiss=1 learned=1 unchanged=1")
        }

        static func verifyExplanation(_ state: String, store: WorkbenchStore, window: NSWindow)
            async throws
        {
            store.showRunner = true
            try await Task.sleep(for: .milliseconds(600))
            guard let sheet = window.attachedSheet else { throw fail("missing runner") }
            let draft = store.selected
            let size = sheet.frame.size
            func check() throws {
                guard !store.running, store.selected == draft, sheet.frame.size == size,
                    window.attachedSheet === sheet,
                    find("runner.cookies", in: sheet.contentView)?.selected == false
                else { throw fail("explaining changed the run or its owner") }
            }
            func openPanel(_ name: String) throws -> NSWindow {
                guard
                    let panel = sheet.childWindows?.first(where: {
                        $0.isVisible && find(name, in: $0.contentView) != nil
                    })
                else { throw fail("missing explanation " + name) }
                return panel
            }
            try check()
            if state == "explain-label" {
                // The same control must continue to toggle on an ordinary click.
                try await click("runner.cookies", in: sheet)
                guard find("runner.cookies", in: sheet.contentView)?.selected == true else {
                    throw fail("normal click did not toggle")
                }
                try await click("runner.cookies", in: sheet)
                try check()
                for label in ["Stop on failure", "Use run-local cookies"] {
                    try await click("explain." + label, in: sheet, modifiers: .option)
                    let panel = try openPanel("definition." + label)
                    try check()
                    if label == "Stop on failure" {
                        try await key("\u{1b}", 53, in: panel)
                        guard !panel.isVisible else { throw fail("explanation Escape") }
                    }
                }
            } else {
                try await click("guide.runner", in: sheet)
                let panel = try openPanel("guide.terms")
                try await click("guide.terms", in: panel)
                try await click("terms.pick.Use run-local cookies", in: panel)
                _ = try openPanel("definition.Use run-local cookies")
                try await click("terms.back", in: panel)
                _ = try openPanel("terms.search")
                if state == "explain-search" {
                    try await click("terms.search", in: panel)
                    guard let editor = panel.firstResponder as? NSTextView else {
                        throw fail("glossary search focus")
                    }
                    editor.insertText("SSE", replacementRange: editor.selectedRange())
                    try await Task.sleep(for: .milliseconds(200))
                    try await key("\r", 36, in: panel)
                    _ = try openPanel("definition.Server-sent events")
                    try await click("terms.chapter.streams", in: panel)
                    _ = try openPanel("guide.chapter")
                    try await click("terms.back", in: panel)
                    _ = try openPanel("definition.Server-sent events")
                }
                try check()
            }
            print("RILL_EXPLAIN_OK " + state)
        }

        static func verifyGuide(_ state: String, store: WorkbenchStore, window: NSWindow)
            async throws
        {
            let topic: String
            switch state {
            case "guide-tls":
                store.showTLS = true
                topic = "tls"
            case "guide-settings":
                store.settingsSection = .limits
                topic = "response"
            case "guide-sse":
                store.showLiveStreams = true
                topic = "streams"
            case "guide-mqtt":
                store.showBrokers = true
                topic = "brokers"
            default: topic = "headers"
            }
            try await Task.sleep(for: .milliseconds(550))
            let owner = window.attachedSheet ?? window
            if state == "guide-sse" {
                try await click("picker.Protocol", in: owner)
                let list = try dropdown("Protocol", in: owner)
                try await click("choice.Server-sent events", in: list)
            }
            let initialSize = owner.frame.size
            let initial = store.selected
            func open() async throws -> NSWindow {
                try await click("guide." + topic, in: owner)
                guard
                    let card = owner.childWindows?.first(where: {
                        $0.isVisible && find("guide.summary", in: $0.contentView) != nil
                    }), find("guide.read", in: card.contentView) != nil,
                    owner.frame.size == initialSize
                else { throw fail("missing guide or changed owner geometry for " + state) }
                return card
            }
            let panel = try await open()
            try await click("guide.read", in: panel)
            guard find("guide.chapter", in: panel.contentView) != nil else {
                throw fail("missing chapter")
            }
            try await click("guide.read", in: panel)
            guard find("guide.summary", in: panel.contentView) != nil else {
                throw fail("missing quick guide")
            }
            try await key("\u{1b}", 53, in: panel)
            guard !panel.isVisible, owner.isVisible, owner.frame.size == initialSize,
                store.selected == initial, !store.running
            else { throw fail("guide dismissal disturbed its owner") }
            _ = try await open()
        }

        static func verifySuggestions(_ state: String, store: WorkbenchStore, window: NSWindow)
            async throws
        {
            if state == "header-browser" {
                try await click("suggest.keys", in: window)
                guard
                    let panel = window.childWindows?.first(where: {
                        $0.isVisible && find("choice.Accept", in: $0.contentView) != nil
                    }),
                    panel.frame.height <= 326
                else { throw fail("header browser") }
                return
            }
            func type(
                _ prefix: String, into name: String = "suggest.key", fits: Bool = true
            ) async throws {
                try await click(name, in: window)
                guard let field = find(name, in: window.contentView),
                    let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                    field.convert(field.bounds, to: editor).intersects(editor.visibleRect)
                else { throw fail("header focus for " + name) }
                // Replace the actual selection. After Tab the window's shared field editor
                // can still have a selection from the preceding (longer) field.
                editor.selectAll(nil)
                editor.insertText(prefix, replacementRange: editor.selectedRange())
                let caret = NSRange(location: prefix.utf16.count, length: 0)
                // Focus, selection and the measured suffix can arrive in different updates.
                // Require a settled match, without retyping or accepting a missing proposal.
                var matches = 0
                var status = ""
                for _ in 0..<30 {
                    try await Task.sleep(for: .milliseconds(40))
                    window.contentView?.layoutSubtreeIfNeeded()
                    let visible = find("suggest.suffix", in: window.contentView) != nil
                    let announced = find("suggest.tabHint", in: window.contentView) != nil
                    let clipped = find("suggest.clipped", in: window.contentView) != nil
                    let focused = window.firstResponder === editor
                    let atEnd = editor.selectedRange() == caret
                    let header = store.selected?.headers.first
                    let value = name == "suggest.key" ? header?.name : header?.value
                    let typed = editor.string == prefix && value == prefix
                    if focused, atEnd, typed, visible == fits, announced == fits, clipped != fits {
                        matches += 1
                        if matches == 2 { return }
                    } else {
                        matches = 0
                    }
                    status =
                        "focus=\(focused) end=\(atEnd) typed=\(typed) "
                        + "visible=\(visible) announced=\(announced) clipped=\(clipped)"
                }
                throw fail("suggestion for \(prefix) (fits=\(fits)) \(status)")
            }
            func command(_ key: String, _ code: UInt16) async throws {
                guard
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber,
                        context: nil, characters: key, charactersIgnoringModifiers: key,
                        isARepeat: false, keyCode: code)
                else { throw fail("suggestion key") }
                NSApp.sendEvent(event)
                try await Task.sleep(for: .milliseconds(200))
            }
            func check(_ name: String) throws {
                guard store.selected?.headers.first?.name == name,
                    find("suggest.suffix", in: window.contentView) == nil,
                    window.childWindows?.contains(where: {
                        $0.isVisible && find("choices", in: $0.contentView) != nil
                    }) != true
                else { throw fail("header selection or dismissal for " + name) }
            }
            try await type("Coo")
            guard store.selected?.headers.first?.name == "Coo" else {
                throw fail("hint modified draft")
            }
            try await command("\u{1b}", 53)
            try check("Coo")
            // The key column is capped at 280 pt. An otherwise valid completion
            // wider than the column must leave Tab available for focus traversal.
            var sample = RequestDraft()
            sample.headers = [Field(name: "X-Wide-" + String(repeating: "W", count: 96))]
            store.workspace.requests.append(sample)
            defer { store.workspace.requests.removeAll { $0.id == sample.id } }
            try await type("X-Wide", fits: false)
            try await command("\t", 48)
            try check("X-Wide")
            guard (window.firstResponder as? NSTextView)?.string != "X-Wide" else {
                throw fail("a hidden completion consumed Tab")
            }
            try await type("Acce")
            try await click("suggest.value", in: window)
            try check("Acce")
            try await type("Accep")
            try await command("\t", 48)
            try check("Accept")
            try await type("app", into: "suggest.value")
            try await command("\t", 48)
            guard store.selected?.headers.first?.value.hasPrefix("application/") == true else {
                throw fail("inline header value")
            }
            try await click("suggest.value", in: window)
            guard let editor = window.firstResponder as? NSTextView else {
                throw fail("value focus")
            }
            editor.insertText(
                "", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            if state == "header-hint" {
                try await type("Content-T")
            } else {
                try await type("Coo")
                try await click("suggest.keys", in: window)
                guard
                    let list = window.childWindows?.first(where: {
                        $0.isVisible && find("choices", in: $0.contentView) != nil
                    })
                else { throw fail("header choices") }
                try await click("choice.Cookie", in: list)
                try check("Cookie")
            }
        }

        static func verifyQueryChecks(store: WorkbenchStore, window: NSWindow) async throws {
            let draft = store.selected
            try await click("graphql.checks", in: window)
            try await Task.sleep(for: .milliseconds(350))
            guard let sheet = window.attachedSheet else { throw fail("query checks sheet") }
            let size = sheet.frame.size
            try await click("graphql.checks.schema", in: sheet)
            try await click("graphql.schema.checks", in: sheet)
            guard size.width == 580, size.height == 424, sheet.frame.size == size,
                find("graphql.checks.legacy", in: sheet.contentView) != nil, !store.running,
                store.selected == draft
            else { throw fail("local schema navigation \(size)") }
        }

        // Kept alive until the isolated snapshot process exits so in-flight captures
        // measure real work against loopback only.
        private static let runnerServer = MockServer()

        static func verifyRunnerActivity(_ state: String, store: WorkbenchStore, window: NSWindow)
            async throws
        {
            guard capturing, !store.allowsLocalSpaces, preferences !== UserDefaults.standard else {
                throw fail("runner review must use a disposable workspace")
            }
            openAgentSample(in: store)
            try await connectCollectionFixture(
                store, server: runnerServer, payments: true, delayed: true)
            guard store.workspace.requests.allSatisfy({ URL(string: $0.url)?.host == "127.0.0.1" })
            else {
                throw fail("non-loopback preview target")
            }
            store.workspace.selectedEnvironmentID = store.workspace.environments.first?.id
            store.selection = store.workspace.requests.first?.id
            store.showRunner = true
            try await Task.sleep(for: .milliseconds(600))
            guard let sheet = window.attachedSheet else { throw fail("missing runner") }
            if state == "load-flight" {
                try await click("tab.Load test", in: sheet)
                try await click("picker.Request", in: sheet)
                let list = try dropdown("Request", in: sheet)
                try await click("choice.List customers", in: list)
            } else {
                if state == "matrix-flight" { try await click("tab.Environment matrix", in: sheet) }
                try await click("runner.Iterations.increase", in: sheet)
                try await click("runner.Delay.increase", in: sheet)
            }
            let size = sheet.frame.size
            try await click("runner.run", in: sheet)
            try await Task.sleep(for: .milliseconds(800))
            guard find("runner.activity", in: sheet.contentView) != nil,
                find("runner.cancel", in: sheet.contentView) != nil, size == sheet.frame.size
            else { throw fail("missing live runner or unstable layout") }
            if state == "runner-cancel" {
                try await click("runner.cancel", in: sheet)
                for _ in 0..<30 where find("runner.run", in: sheet.contentView) == nil {
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard find("runner.activity", in: sheet.contentView) == nil,
                    find("runner.run", in: sheet.contentView) != nil
                else { throw fail("cancel run") }
            }
        }
    }
#endif
