#if DEBUG
    import Combine
    import RillCore
    import SwiftUI

    /// Only mounted in the synthetic click test. Use real window events outside the text.
    struct ControlProbe: NSViewRepresentable {
        let name: String
        var selected = false
        final class Marker: NSView {
            var selected = false
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
        func makeNSView(context: Context) -> Marker { Marker() }
        func updateNSView(_ view: Marker, context: Context) {
            view.identifier = NSUserInterfaceItemIdentifier(name)
            view.selected = selected
        }
    }

    extension RillPreview {
        static let checkingClipboard =
            capturing && CommandLine.arguments.contains("response-copy")

        static func verifyClipboard(in window: NSWindow, store: WorkbenchStore) async throws {
            guard checkingClipboard, var exchange = store.response else {
                throw fail("missing response")
            }
            func confirmed(_ name: String, beside: Bool = false) -> Bool {
                guard let button = find(name, in: window.contentView) else { return false }
                return CopyFeedback.visible(near: button, beside: beside)
            }
            let board = MessageClipboard.previewBoard
            defer { board.releaseGlobally() }
            let sample = exchange
            exchange.headers = [
                Field(name: "X-Tag", value: "one"), Field(name: "X-Tag", value: "two"),
            ]
            store.response = exchange
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            responseFormatting.send(false)
            try await Task.sleep(for: .milliseconds(270))
            try await verifyResponseZoom(in: window, body: exchange.body)
            try await click("copy.body", in: window)
            guard board.data(forType: NSPasteboard.PasteboardType("public.data")) == exchange.body
            else { throw fail("copy response bytes") }
            guard board.string(forType: .string) == exchange.text
            else { throw fail("copy UTF-8 text") }
            guard confirmed("copy.body") else { throw fail("copy response feedback") }
            responseSections.send("Headers")
            try await Task.sleep(for: .milliseconds(270))
            try await click("copy.value", in: window)
            guard let value = board.string(forType: .string), ["one", "two"].contains(value),
                confirmed("copy.value", beside: true)
            else { throw fail("copy one header value") }
            try await click("copy.headers", in: window)
            guard board.string(forType: .string) == "X-Tag: one\r\nX-Tag: two",
                confirmed("copy.headers")
            else { throw fail("copy repeated headers") }
            try await click("copy.menu", in: window)
            guard
                let menu = window.childWindows?.first(where: { $0.isVisible })
                    ?? window.attachedSheet
            else {
                throw fail("missing copy menu")
            }
            try await key("\u{f729}", 115, in: menu)
            try await key("\r", 36, in: menu)
            guard board.string(forType: .string) == String(exchange.status), confirmed("copy.menu")
            else { throw fail("copy status from keyboard menu") }
            // A competing pasteboard write should show a local failure, never stale success.
            guard let all = find("copy.headers", in: window.contentView) else {
                throw fail("missing header button")
            }
            CopyFeedback.$source.withValue(CopyFeedback(all)) {
                MessageClipboard.copyBytes { Data("late write".utf8) }
            }
            board.clearContents()
            board.setString("newer", forType: .string)
            try await Task.sleep(for: .milliseconds(270))
            guard board.string(forType: .string) == "newer",
                CopyFeedback.visible(near: all, success: false)
            else { throw fail("intervening clipboard write") }
            store.response = sample
            try await Task.sleep(for: .milliseconds(270))
            try await click("copy.value", in: window)
            guard confirmed("copy.value", beside: true) else { throw fail("replace failure") }
            print("RILL_CLIPBOARD_OK bytes=1 value=1 headers=2 anchors=4 conflict=1")
        }

        private static func verifyResponseZoom(in window: NSWindow, body: Data) async throws {
            func pointSize() throws -> CGFloat {
                guard
                    let text = find(
                        "rill.response.text", in: window.contentView, as: NSTextView.self),
                    let font = text.font, text.string.utf8.elementsEqual(body)
                else { throw fail("missing or changed response text during zoom") }
                return font.pointSize
            }
            let original = try pointSize()
            try await click("response.zoom.in", in: window)
            guard try pointSize() > original else { throw fail("zoom in") }
            try await click("response.zoom.out", in: window)
            guard try pointSize() == original else { throw fail("undo zoom in") }
            try await click("response.zoom.out", in: window)
            guard try pointSize() < original else { throw fail("zoom out") }
            try await click("response.zoom.reset", in: window)
            guard try pointSize() == original else { throw fail("reset response zoom") }
        }

        static func verifyResponseFind(in window: NSWindow, store: WorkbenchStore) async throws {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(270))
            guard let exchange = store.response else { throw fail("missing Find fixture") }
            let original = exchange.previewText(pretty: true)
            let query = "userId"
            let matches = original.ranges(of: query).map { NSRange($0, in: original) }
            guard matches.count == 3, original.contains("\n")
            else { throw fail("expected three matches in pretty JSON") }
            let (first, second, third) = (matches[0], matches[1], matches[2])

            func response() throws -> NSTextView {
                guard
                    let view = find(
                        "rill.response.text", in: window.contentView, as: NSTextView.self),
                    view.enclosingScrollView?.isFindBarVisible == false
                else { throw fail("missing response or unexpected system Find bar") }
                guard view.string == original, store.response?.body == exchange.body,
                    store.response?.id == exchange.id
                else { throw fail("Find changed the response") }
                return view
            }
            func field() throws -> NSTextView {
                guard find("find.close", in: window.contentView) != nil,
                    let editor = window.firstResponder as? NSTextView, editor.isFieldEditor
                else { throw fail("response Find did not receive keyboard focus") }
                return editor
            }
            // Wait for the debounced search to publish the real UTF-16 selection.
            func expect(_ range: NSRange?, after action: String) async throws {
                for _ in 0..<40 {
                    let selection = try response().selectedRange()
                    if let range {
                        if selection == range { return }
                    } else if selection.length == 0 {
                        return
                    }
                    try await Task.sleep(for: .milliseconds(30))
                }
                throw fail("unexpected response selection after " + action)
            }
            func type(_ value: String, expecting range: NSRange?) async throws {
                let editor = try field()
                editor.insertText(
                    value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count)
                )
                // A pending lookup can clear a stale match before it reports no results.
                if range == nil { try await Task.sleep(for: .milliseconds(300)) }
                try await expect(range, after: value)
                guard try field().string == value else { throw fail("Find lost the query") }
            }
            func open() async throws {
                try await click("response.find", in: window)
                guard try field().string.isEmpty else { throw fail("unexpected initial query") }
                try await type(query, expecting: first)
            }

            try await open()
            try await click("find.next", in: window)
            try await expect(second, after: "Next")
            try await click("find.previous", in: window)
            try await expect(first, after: "Previous")
            try await key("\r", 36, in: window)
            try await expect(second, after: "Return")
            for (flags, match) in [
                (NSEvent.ModifierFlags.command, third),
                (NSEvent.ModifierFlags([.command, .shift]), second),
            ] {
                _ = try field()
                let character = flags.contains(.shift) ? "G" : "g"
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    guard
                        let event = NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: flags,
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, characters: character,
                            charactersIgnoringModifiers: character, isARepeat: false, keyCode: 5)
                    else { throw fail("Find keyboard navigation") }
                    NSApp.sendEvent(event)
                }
                try await Task.sleep(for: .milliseconds(180))
                try await expect(match, after: flags.contains(.shift) ? "⇧⌘G" : "⌘G")
            }
            try await type("USERID", expecting: first)
            try await click("find.case", in: window)
            try await expect(nil, after: "Match case")
            try await click("find.case", in: window)
            try await expect(first, after: "Ignore case")
            try await type("missingKey", expecting: nil)
            try await type(query, expecting: first)
            try await click("find.clear", in: window)
            try await expect(nil, after: "Clear")
            guard try field().string.isEmpty else { throw fail("Find did not clear") }
            try await click("find.close", in: window)
            guard find("find.close", in: window.contentView) == nil else {
                throw fail("Find did not close")
            }
            try await open()
            print(
                "RILL_RESPONSE_FIND_OK focus first next previous keyboard case no-match clear close reopen"
            )
        }

        static let checkingControls =
            isRendering
            && CommandLine.arguments.contains(
                where: [
                    "control-clicks", "payload-zoom", "graphql-zoom", "collection-actions",
                    "request-rename",
                    "method-colors",
                    "about", "welcome-demo", "welcome-failure", "welcome-returning",
                    "library-actions", "library-scale", "motion-idle", "motion-hidden",
                    "collection-actions-ai",
                    "collection-review",
                    "request-flight", "response-find", "response-spacing",
                    "response-spacing-request",
                    "tls-dropdown",
                    "dropdown-edge", "checks-preview", "preview-format", "live-http", "live-curl",
                    "rail-actions",
                ]
                .contains)

        static func verifyAbout(in window: NSWindow) async throws -> NSWindow {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(250))
            guard let menu = NSApp.mainMenu?.items.first?.submenu,
                let index = menu.items.firstIndex(where: { $0.title == "About Rill" })
            else { throw fail("About Rill command") }
            menu.performActionForItem(at: index)
            try await Task.sleep(for: .milliseconds(500))
            guard
                let panel = NSApp.windows.first(where: { $0.title == "About Rill" && $0.isVisible }
                ),
                abs(panel.frame.width - RillDialogLayout.decision.width) <= 1,
                panel.frame.height < 350
            else { throw fail("compact About window") }
            func reader(in view: NSView) -> NSTextView? {
                if let text = view as? MessageTextView { return text }
                for child in view.subviews {
                    if let text = reader(in: child) { return text }
                }
                return nil
            }
            for document in RillLegalDocument.allCases {
                let expected = try await document.read()
                try await click("about." + document.rawValue, in: panel)
                try await Task.sleep(for: .milliseconds(250))
                guard let sheet = panel.attachedSheet, let root = sheet.contentView,
                    let text = reader(in: root), !text.isEditable, text.string == expected
                else { throw fail("About reader for " + document.rawValue) }
                try await key("\u{1b}", 53, in: sheet)
                try await Task.sleep(for: .milliseconds(250))
            }
            guard panel.attachedSheet == nil else { throw fail("About reader dismissal") }
            print("RILL_ABOUT_OK window=\(panel.frame.size) documents=2")
            return panel
        }

        static func verifyRail(in window: NSWindow, store: WorkbenchStore) async throws {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            guard let request = store.selected else { throw fail("missing test request") }
            guard let root = window.contentView else { throw fail("missing window") }
            func editorSplit(_ view: NSView) -> NSSplitView? {
                if view.identifier?.rawValue == "rill.request.split" { return view as? NSSplitView }
                for child in view.subviews {
                    if let match = editorSplit(child) { return match }
                }
                return nil
            }
            let original = root.bounds.size
            for size in [
                CGSize(width: 1050, height: 700), CGSize(width: 1440, height: 920), original,
            ] {
                window.setContentSize(size)
                try await Task.sleep(for: .milliseconds(350))
                root.layoutSubtreeIfNeeded()
                guard let split = editorSplit(root), let last = split.arrangedSubviews.last else {
                    throw fail("missing editor split")
                }
                for pane in split.arrangedSubviews {
                    guard pane.subviews.first?.frame == pane.bounds else {
                        throw fail("editor content did not follow the resized pane")
                    }
                }
                let frame = last.convert(last.bounds, to: root)
                let footer = root.isFlipped ? root.bounds.maxY - frame.maxY : frame.minY
                guard abs(frame.maxX - root.bounds.maxX) <= 2, (24...52).contains(footer) else {
                    throw fail("response frame \(frame) in \(root.bounds.size) window")
                }
            }
            print("RILL_RAIL_RESIZE_OK")
            let tabs = store.editor.openTabs
            try await click("rail.home", in: window)
            guard store.selection == nil, store.editor.openTabs == tabs else {
                throw fail("Home must keep the open tabs")
            }
            guard !tabs.isEmpty, store.canCycleTabs else {
                throw fail("Home disabled navigation to an open tab")
            }
            store.cycleTab(1)
            guard store.selection == tabs.first, store.canCycleTabs == (tabs.count > 1) else {
                throw fail("Next Tab from Home")
            }
            store.openSpaceTab()
            let withLibrary = store.editor.openTabs
            store.selection = nil
            store.cycleTab(-1)
            guard withLibrary.count > 1, store.selection == withLibrary.last else {
                throw fail("Previous Tab from Home")
            }
            store.cycleTab(1)
            guard store.selection == withLibrary.first, store.editor.openTabs == withLibrary,
                let library = store.editor.spaceTabID
            else { throw fail("Next Tab should wrap without changing the tab order") }
            store.closeTab(library)
            print("RILL_HOME_TABS_OK")
            try await Task.sleep(for: .milliseconds(300))
            _ = try await openSearch(in: window)
            try await key("\u{1b}", 53, in: window, throughApplication: true)
            guard !store.showPalette else { throw fail("rail search dismissal") }
            let sheets: [(String, ReferenceWritableKeyPath<WorkbenchStore, Bool>)] = [
                ("tools", \.showToolBrowser), ("cookies", \.showCookies),
                ("runner", \.showRunner),
                ("help", \.showHelp),
            ]
            for (name, flag) in sheets {
                try await click("rail." + name, in: window)
                guard store[keyPath: flag], window.attachedSheet != nil else {
                    throw fail("rail did not open " + name)
                }
                store[keyPath: flag] = false
                for _ in 0..<50 where window.attachedSheet != nil {
                    try await Task.sleep(for: .milliseconds(40))
                }
                guard window.attachedSheet == nil else { throw fail("sheet remained open") }
            }
            try await click("rail.settings", in: window)
            guard store.settingsSection == .general else { throw fail("rail Settings") }
            store.closeSettings()
            guard store.selected == request, store.editor.openTabs == tabs else {
                throw fail("rail changed the current request")
            }
            print("RILL_RAIL_OK home search tools cookies runner help settings retained-tabs")
        }

        static func verifySearchFocus(in window: NSWindow, store: WorkbenchStore) async throws {
            guard let request = store.selected else { throw fail("missing request before search") }
            let tabs = store.editor.openTabs
            // Command shortcuts are only available in the active workbench. Restore
            // window activation if needed before the test, never the field's focus.
            func requireKeyWindow() async throws {
                guard !window.isKeyWindow || !NSApp.isActive else { return }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                for _ in 0..<40 {
                    try await Task.sleep(for: .milliseconds(50))
                    if window.isKeyWindow && NSApp.isActive { return }
                }
                throw fail("inactive Search test window")
            }
            for button in [nil, "rail.search", "toolbar.search", "footer.search", nil] {
                let route = button ?? "⌘K"
                try await requireKeyWindow()
                try await key("l", 37, in: window, throughApplication: true, modifiers: .command)
                try await requireKeyWindow()
                guard let address = window.firstResponder as? NSTextView,
                    address.isFieldEditor, address.string == request.url
                else { throw fail("request address before " + route) }
                let field = try await openSearch(in: window, button: button)
                // Use the actual responder chain. Inserting directly into a captured
                // NSTextView would still work if another control had stolen focus.
                try sendKey("m", 46, in: window, throughApplication: true)
                try await key("o", 31, in: window, throughApplication: true)
                guard window.firstResponder === field, field.string == "mo",
                    let palette = find("search.palette", in: window.contentView),
                    palette.bounds.height > 68, store.selected == request
                else { throw fail("first keystrokes in search via " + route) }
                if button == "rail.search" {
                    try await click("find.clear", in: window)
                    try await key("s", 1, in: window, throughApplication: true)
                    guard window.firstResponder === field, field.string == "s" else {
                        throw fail("typing after clearing search")
                    }
                }
                if button == nil {
                    try await key(
                        "w", 13, in: window, throughApplication: true, modifiers: .command)
                } else {
                    try await key("\u{1b}", 53, in: window, throughApplication: true)
                }
                guard window.isVisible, !store.showPalette, store.selected == request,
                    store.editor.openTabs == tabs, !store.running
                else { throw fail("dismiss only search via " + route) }
                print("RILL_SEARCH_INPUT_OK", route)
            }
            print("RILL_SEARCH_SHORTCUTS_OK")
        }

        /// Check the first visible field during arrival, without waiting for the animation.
        static func openSearch(in window: NSWindow, button: String? = "rail.search") async throws
            -> NSTextView
        {
            if let button {
                guard let trigger = find(button, in: window.contentView) else {
                    throw fail("missing " + button)
                }
                let point = NSPoint(x: trigger.bounds.midX, y: trigger.bounds.midY)
                try postSelectorClick(at: trigger.convert(point, to: nil), in: window)
            } else {
                try sendKey("k", 40, in: window, throughApplication: true, modifiers: .command)
            }
            for _ in 0..<200 {
                if find("search.query", in: window.contentView) != nil { break }
                try await Task.sleep(for: .milliseconds(1))
            }
            let route = button ?? "⌘K"
            guard let palette = find("search.palette", in: window.contentView) else {
                throw fail("no search palette via \(route), key window: \(window.isKeyWindow)")
            }
            guard window.attachedSheet == nil, abs(palette.bounds.height - 68) <= 1,
                abs(palette.bounds.width - 600) <= 1
            else { throw fail("search geometry via \(route): \(palette.bounds.size)") }
            guard let query = find("search.query", in: window.contentView),
                let field = window.firstResponder as? NSTextView, field.isFieldEditor,
                field.string.isEmpty,
                field.convert(field.bounds, to: nil).intersects(
                    query.convert(query.bounds, to: nil))
            else { throw fail("initial keyboard focus via " + route) }
            print("RILL_SEARCH_COMPACT_OK")
            return field
        }

        static func find(_ name: String, in root: NSView?) -> ControlProbe.Marker? {
            find(name, in: root, as: ControlProbe.Marker.self)
        }

        static func find<T: NSView>(
            _ name: String, in root: NSView?, as type: T.Type, matching: (T) -> Bool = { _ in true }
        ) -> T? {
            guard let root else { return nil }
            if let match = root as? T, match.identifier?.rawValue == name,
                !match.visibleRect.isEmpty, matching(match)
            {
                return match
            }
            for child in root.subviews {
                if let match = find(name, in: child, as: type, matching: matching) { return match }
            }
            return nil
        }
        static func fail(_ message: String) -> CocoaError {
            fputs("Control test failed: \(message)\n", stderr)
            return CocoaError(.coderInvalidValue)
        }
        // A field editor can track mouseDown synchronously until it dequeues mouseUp.
        // Queue the full click before AppKit starts handling either event.
        static func postSelectorClick(at point: NSPoint, in window: NSWindow, count: Int = 1) throws
        {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                        clickCount: count, pressure: type == .leftMouseDown ? 1 : 0)
                else { throw fail("selector mouse event") }
                NSApp.postEvent(event, atStart: false)
            }
        }
        static func selectorClick(at point: NSPoint, in window: NSWindow, count: Int = 1)
            async throws
        {
            try postSelectorClick(at: point, in: window, count: count)
            try await Task.sleep(for: .milliseconds(80))
        }
        static func clickReviewButton(_ name: String, in window: NSWindow) async throws {
            // The last reply can still be wrapping while the transcript scrolls.
            // Re-read the real control after layout and issue exactly one click.
            var previous: NSRect?
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(100))
                window.contentView?.layoutSubtreeIfNeeded()
                guard let button = find(name, in: window.contentView), button.window === window,
                    !button.bounds.isEmpty
                else {
                    previous = nil
                    continue
                }
                guard button.visibleRect.contains(button.bounds.insetBy(dx: 1, dy: 1)) else {
                    button.scrollToVisible(button.bounds.insetBy(dx: 0, dy: -12))
                    previous = nil
                    continue
                }
                let frame = button.convert(button.bounds, to: nil)
                if frame == previous {
                    try await selectorClick(at: NSPoint(x: frame.midX, y: frame.midY), in: window)
                    try await Task.sleep(for: .milliseconds(230))
                    return
                }
                previous = frame
            }
            throw fail("Review control did not settle in view: " + name)
        }

        static func click(
            _ name: String, in target: NSWindow, trailing: Bool = false,
            modifiers: NSEvent.ModifierFlags = []
        ) async throws {
            let centerClick = checkingTools || name.hasPrefix("confirmation.")
            if centerClick {
                NSApp.activate(ignoringOtherApps: true)
                target.makeKeyAndOrderFront(nil)
                for _ in 0..<20 where !target.isKeyWindow {
                    try await Task.sleep(for: .milliseconds(50))
                }
                target.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
            }
            guard let mark = find(name, in: target.contentView) else {
                throw fail("missing \(name)")
            }
            let rect = mark.bounds
            let point = mark.convert(
                NSPoint(
                    x: trailing ? rect.maxX - 4 : centerClick ? rect.midX : rect.minX + 4,
                    y: rect.midY), to: nil)
            if checkingLayout {
                try await selectorClick(at: point, in: target)
                try await Task.sleep(for: .milliseconds(230))
                return
            }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point,
                        modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: target.windowNumber, context: nil, eventNumber: 1,
                        clickCount: 1, pressure: 1)
                else { throw fail("mouse event") }
                if checkingTools { NSApp.sendEvent(event) } else { target.sendEvent(event) }
                try await Task.sleep(for: .milliseconds(40))
            }
            try await Task.sleep(for: .milliseconds(230))
        }
        static func key(
            _ character: String, _ code: UInt16, in target: NSWindow,
            throughApplication: Bool = false, modifiers: NSEvent.ModifierFlags = []
        ) async throws {
            try sendKey(
                character, code, in: target, throughApplication: throughApplication,
                modifiers: modifiers)
            try await Task.sleep(for: .milliseconds(150))
        }
        static func sendKey(
            _ character: String, _ code: UInt16, in target: NSWindow,
            throughApplication: Bool = false, modifiers: NSEvent.ModifierFlags = []
        ) throws {
            guard
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero,
                    modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: target.windowNumber, context: nil, characters: character,
                    charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)
            else { throw fail("key event") }
            if throughApplication { NSApp.sendEvent(event) } else { target.sendEvent(event) }
        }
        static func dropdown(_ title: String, in window: NSWindow, actions: Bool = false) throws
            -> NSWindow
        {
            guard let mark = find(actions ? title : "picker." + title, in: window.contentView),
                let panel = window.childWindows?.first(where: {
                    $0.isVisible && find(actions ? "actions" : "choices", in: $0.contentView) != nil
                }), let screen = panel.screen
            else { throw fail("missing dropdown for " + title) }
            let trigger = window.convertToScreen(mark.convert(mark.bounds, to: nil))
            guard abs(panel.frame.maxY - (trigger.minY - 6)) < 1,
                screen.visibleFrame.contains(panel.frame), panel.frame.height >= 50
            else {
                throw fail("placement of \(title) at \(trigger) with panel \(panel.frame)")
            }
            return panel
        }

        static func verifyLiveFormat(_ title: String, in window: NSWindow, store: WorkbenchStore)
            async throws
        {
            guard var draft = store.selected else { throw fail("missing sample") }
            draft.url = "https://example.test/customers?filter=private-sample"
            store.update(draft)
            let menu = try await verifyDropdown("Preview format", in: window, store: store)
            try await click("choice." + title, in: menu)
            try await Task.sleep(for: .milliseconds(650))
            let rendered = try LiveRequestRepresentation(
                draft, environment: store.environment, profiles: store.workspace.authProfiles ?? [],
                representation: title == "Raw HTTP" ? .http : .command(.curl),
                revealValues: false)
            guard
                let editor = find("rill.preview.text", in: window.contentView, as: NSTextView.self),
                !menu.isVisible, !store.running, !editor.string.contains("private-sample"),
                editor.string.utf8.elementsEqual(rendered.text.utf8),
                editor.layoutManager?.temporaryAttribute(
                    .foregroundColor, atCharacterIndex: 0, effectiveRange: nil) != nil
            else { throw fail("masked, highlighted " + title) }
            print("RILL_LIVE_FORMAT_OK " + title)
        }

        static func verifyDropdown(_ title: String, in window: NSWindow, store: WorkbenchStore)
            async throws -> NSWindow
        {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(270))
            func openMenu() async throws -> NSWindow {
                // Wait for the owner to regain focus after a sheet closes.
                for _ in 0..<30 where !window.isKeyWindow {
                    try await Task.sleep(for: .milliseconds(50))
                }
                try await click("picker." + title, in: window)
                return try dropdown(title, in: window)
            }
            var panel = try await openMenu()
            if title == "TLS profile" {
                guard let trigger = find("picker." + title, in: window.contentView),
                    abs(trigger.bounds.height - RillControlSize.standard.height) < 1,
                    trigger.bounds.width >= 220,
                    let selected = find("choice.System trust", in: panel.contentView),
                    selected.selected, abs(selected.bounds.height - 54) < 1,
                    abs(panel.frame.width - 350) < 1
                else { throw fail("TLS field or detailed choice dimensions") }
                let frame = trigger.convert(trigger.bounds, to: nil)
                try await key("\u{f701}", 125, in: panel)
                try await key("\u{1b}", 53, in: panel)
                guard !panel.isVisible, store.selected?.tlsProfileID == nil,
                    trigger.convert(trigger.bounds, to: nil) == frame
                else { throw fail("TLS menu dismissal changed the profile or field layout") }
                print("RILL_TLS_FIELD_OK", frame.size, "escape unchanged")
                panel = try await openMenu()
            }
            if title == "HTTP method" {
                guard let original = store.selected, let custom = HTTPMethod(rawValue: "PROPFIND")
                else { throw fail("method fixture") }
                var sent = false
                let observation = store.$running.sink { if $0 { sent = true } }
                defer { observation.cancel() }

                func edit(_ color: MethodSwatch? = nil) async throws -> NSWindow {
                    let menu = try await openMenu()
                    if color != nil, find("choice.PROPFIND", in: menu.contentView)?.selected != true
                    {
                        throw fail("missing selected custom method")
                    }
                    // End reaches both the create and edit actions.
                    try await key("\u{f72b}", 119, in: menu)
                    try await key("\r", 36, in: menu)
                    try await Task.sleep(for: .milliseconds(500))
                    guard let dialog = window.attachedSheet,
                        let field = dialog.firstResponder as? NSTextView, field.isFieldEditor
                    else { throw fail("custom method field was not focused") }
                    if let color {
                        guard field.string == custom.rawValue,
                            find("method.color." + color.name, in: dialog.contentView)?.selected
                                == true,
                            MethodColors.shared.swatch(for: custom) == color,
                            MethodColors(preferences: preferences).swatch(for: custom) == color
                        else { throw fail("custom method did not retain " + color.name) }
                    } else {
                        try verifyDialog(dialog)
                        guard field.string.isEmpty else { throw fail("stale custom method") }
                        field.insertText(custom.rawValue, replacementRange: field.selectedRange())
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    return dialog
                }
                func check(_ method: HTTPMethod) async throws {
                    for _ in 0..<30 where window.attachedSheet != nil {
                        try await Task.sleep(for: .milliseconds(40))
                    }
                    var expected = original
                    expected.method = method
                    guard window.attachedSheet == nil else { throw fail("method sheet still open") }
                    guard store.selected == expected, !sent, store.workspace.history.isEmpty else {
                        throw fail("unexpected request after choosing " + method.rawValue)
                    }
                }

                try await click("choice.DELETE", in: panel)
                try await check(.DELETE)
                var dialog = try await edit()
                try await key("\u{1b}", 53, in: dialog)
                try await check(.DELETE)
                dialog = try await edit()
                try await click("method.color.Pink", in: dialog)
                try await click("method.apply", in: dialog)
                try await check(custom)
                for cancel in [true, false] {
                    dialog = try await edit(.pink)
                    try await click("method.color.Blue", in: dialog)
                    guard find("method.color.Blue", in: dialog.contentView)?.selected == true
                    else { throw fail("choose Blue") }
                    if cancel {
                        try await key("\u{1b}", 53, in: dialog)
                    } else {
                        try await click("method.apply", in: dialog)
                    }
                    try await check(custom)
                }
                dialog = try await edit(.blue)
                try await click("method.remove", in: dialog)
                try await check(.GET)
                panel = try await openMenu()
                guard find("choice.GET", in: panel.contentView)?.selected == true,
                    find("choice.PROPFIND", in: panel.contentView) == nil
                else { throw fail("removed custom method remained in the picker") }
                try await click("choice.DELETE", in: panel)
                try await check(.DELETE)
                panel = try await openMenu()
                guard find("choice.DELETE", in: panel.contentView)?.selected == true,
                    find("choice.GET", in: panel.contentView)?.selected == false
                else { throw fail("method row selection") }
                let colors = MethodColors.shared
                guard let lowercase = HTTPMethod(rawValue: "propfind"),
                    colors.swatch(for: lowercase) == .gray, colors.swatch(for: custom) == .blue,
                    Set(HTTPMethod.allCases.map { colors.swatch(for: $0).name }).count
                        == HTTPMethod.allCases.count
                else { throw fail("method color collision") }
                colors.set(.gray, for: custom)
                guard MethodColors(preferences: preferences).swatch(for: custom) == .gray
                else { throw fail("custom color reset") }
                print("RILL_METHOD_COLORS_OK create persist cancel recolor remove sends=0")
            }
            print("RILL_DROPDOWN_PLACEMENT_OK", title)
            return panel
        }

        /// Test the smallest available space with a nested, scrolling action list.
        static func verifyEdge(in window: NSWindow) async throws -> NSWindow {
            guard let root = window.contentView, let screen = window.screen else {
                throw fail("edge window")
            }
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX, y: screen.visibleFrame.minY))
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            var choice: Int?
            let host = NSHostingView(
                rootView:
                    RillMenu("Actions") {
                        RillMenu("Submenu") {
                            ForEach(0..<24, id: \.self) { i in
                                Button("Action \(i)") { choice = i }
                            }
                        }
                        Button("Skip") {}.disabled(true)
                    }
                    .rillMenu().background(ControlProbe(name: "edge"))
            )
            host.frame = NSRect(
                x: root.bounds.midX, y: root.isFlipped ? root.bounds.height - 40 : 6,
                width: 120, height: 34)
            root.addSubview(host)
            try await Task.sleep(for: .milliseconds(220))
            try await click("edge", in: window)
            guard let fallback = window.attachedSheet,
                find("actions", in: fallback.contentView) != nil
            else { throw fail("missing bottom-edge chooser") }
            try await key("\u{f701}", 125, in: fallback)
            try await key("\u{f703}", 124, in: fallback)
            try await key("\u{f72b}", 119, in: fallback)
            try await key("\r", 36, in: fallback)
            try await Task.sleep(for: .milliseconds(300))
            guard choice == 23, window.attachedSheet == nil else { throw fail("nested selection") }
            // Sheet dismissal can return focus to the owner on a later run-loop turn.
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            for _ in 0..<30 {
                if window.isKeyWindow && NSApp.isActive { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            host.setFrameOrigin(
                NSPoint(x: root.bounds.midX, y: root.isFlipped ? root.bounds.height - 138 : 104))
            host.layoutSubtreeIfNeeded()
            try await click("edge", in: window)
            let panel = try dropdown("edge", in: window, actions: true)
            print("RILL_DROPDOWN_EDGE_OK nested=1 sheet=1")
            return panel
        }

        static func verifyGraphQLZoom(in window: NSWindow, store: WorkbenchStore) async throws {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(270))
            guard let root = window.contentView, let draft = store.selected, draft.method == .GET,
                draft.graphql == nil, draft.inactiveGraphQL == nil, draft.body.isEmpty
            else { throw fail("expected an inactive GraphQL editor") }
            func editor(_ source: String) -> NSTextView? {
                find("rill.payload.text", in: root, as: NSTextView.self) { $0.string == source }
            }
            let query = "query { __typename }"
            guard let base = editor(query)?.font?.pointSize, editor("{}")?.font?.pointSize == base
            else { throw fail("missing default GraphQL query or variables") }
            for (action, percent) in [("in", 110), ("in", 120), ("out", 110), ("reset", 100)] {
                // Both editors share the same zoom identifiers. Click the toolbar
                // directly above Query even if Variables is first in the view tree.
                root.layoutSubtreeIfNeeded()
                guard let scroll = editor(query)?.enclosingScrollView else {
                    throw fail("missing GraphQL query viewport")
                }
                let frame = scroll.convert(scroll.bounds, to: nil)
                let button = find("payload.zoom." + action, in: root, as: ControlProbe.Marker.self)
                {
                    let rect = $0.convert($0.bounds, to: nil)
                    return (frame.minX...frame.maxX).contains(rect.midX)
                        && (0...48).contains(rect.midY - frame.maxY)
                }
                guard let button else { throw fail("missing GraphQL query zoom " + action) }
                let rect = button.convert(button.bounds, to: nil)
                try await selectorClick(at: NSPoint(x: rect.midX, y: rect.midY), in: window)
                try await Task.sleep(for: .milliseconds(230))
                let expected = base * CGFloat(percent) / 100
                for source in [query, "{}"] {
                    guard let size = editor(source)?.font?.pointSize, abs(size - expected) < 0.01,
                        store.selected == draft, !store.running
                    else { throw fail("inactive GraphQL zoom at \(percent)% for " + source) }
                }
            }
            guard let queryView = editor(query), window.makeFirstResponder(queryView),
                let command = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, characters: "f", charactersIgnoringModifiers: "f",
                    isARepeat: false, keyCode: 3),
                window.performKeyEquivalent(with: command)
            else { throw fail("GraphQL Find shortcut") }
            try await Task.sleep(for: .milliseconds(260))
            guard let field = window.firstResponder as? NSTextView, field.isFieldEditor,
                queryView.enclosingScrollView?.isFindBarVisible == false
            else { throw fail("GraphQL Find focus") }
            field.insertText("__typename", replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(350))
            guard queryView.selectedRange() == (query as NSString).range(of: "__typename"),
                store.selected == draft
            else { throw fail("Find in Query") }
            try await key("\u{1b}", 53, in: window)
            guard window.firstResponder === queryView, store.selected == draft else {
                throw fail("GraphQL Find dismissal")
            }
            print("RILL_GRAPHQL_ZOOM_OK find=1")
        }

        private static func verifyDisabledPayload(
            _ text: NSTextView, in window: NSWindow, store: WorkbenchStore
        ) async throws {
            guard window.firstResponder === text, text.isEditable, !store.importing,
                let request = store.selected, request.body == text.string,
                let index = store.workspace.requests.firstIndex(where: { $0.id == request.id })
            else { throw fail("editable request body focus") }
            // Disable the actual pane while its AppKit editor has focus.
            store.importing = true
            defer { store.importing = false }
            try await Task.sleep(for: .milliseconds(150))
            guard !text.isEditable,
                !text.shouldChangeText(in: text.selectedRange(), replacementString: "x")
            else { throw fail("disabled request body still accepts changes") }
            if window.firstResponder === text { try await key("x", 7, in: window) }
            guard text.string == request.body, store.selected == request else {
                throw fail("disabled request body changed")
            }
            // Synthetic import result. The read-only view must still follow the model.
            let result = #"{"imported":true}"#
            store.workspace.requests[index].body = result
            try await Task.sleep(for: .milliseconds(150))
            guard !text.isEditable, text.string == result, store.selected?.body == result else {
                throw fail("disabled request body lost model update")
            }
        }

        static func verifyPayloadGutter(in window: NSWindow, store: WorkbenchStore) async throws {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(270))
            guard let text = find("rill.payload.text", in: window.contentView, as: NSTextView.self),
                let scroll = text.enclosingScrollView, let ruler = scroll.verticalRulerView,
                let layout = text.layoutManager, let container = text.textContainer,
                window.makeFirstResponder(text)
            else { throw fail("missing request body or line numbers") }
            try await verifyDisabledPayload(text, in: window, store: store)
            try await Task.sleep(for: .milliseconds(150))
            guard text.isEditable, window.makeFirstResponder(text) else {
                throw fail("request body did not resume editing")
            }
            let sample = "{\n\"name\":\"\"\n}"
            text.insertText(
                sample, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
            try await Task.sleep(for: .milliseconds(100))
            // A zoom can leave both the draft and font correct while shifting the
            // whole document behind an overlaid ruler. Compare actual glyphs.
            guard let base = text.font?.pointSize else { throw fail("missing editor font") }
            func check(_ percent: Int) throws -> CGFloat {
                let right = ruler.convert(ruler.bounds, to: scroll).maxX
                let glyphs = layout.usedRect(for: container)
                let left = text.convert(
                    glyphs.offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y),
                    to: scroll
                ).minX
                guard !glyphs.isEmpty, scroll.rulersVisible, left > right,
                    (percent != 100 || left <= 33),
                    let size = text.font?.pointSize,
                    abs(size - base * CGFloat(percent) / 100) < 0.01,
                    text.string == sample, store.selected?.body == sample
                else {
                    throw fail("payload at \(percent)%: gutter ends at \(right), text at \(left)")
                }
                return left - right
            }
            var percent = 100
            let margin = try check(percent)
            for goal in [200, 70, 100, 120] {
                while goal != percent {
                    let action = goal == 100 ? "reset" : goal > percent ? "in" : "out"
                    try await click("payload.zoom." + action, in: window)
                    percent = goal == 100 ? 100 : percent + (goal > percent ? 10 : -10)
                    guard abs(try check(percent) - margin) < 1 else {
                        throw fail("body text shifted at \(percent)%")
                    }
                }
            }
            text.insertText(
                "", replacementRange: NSRange(location: 0, length: text.string.utf16.count))
            try await Task.sleep(for: .milliseconds(150))
            let caret = text.convert(
                NSPoint(x: text.textContainerOrigin.x + container.lineFragmentPadding, y: 0),
                to: scroll
            ).x
            guard text.string.isEmpty, store.selected?.body == "",
                caret > ruler.convert(ruler.bounds, to: scroll).maxX, caret <= 33
            else { throw fail("misaligned empty editor at \(caret)") }
            print("RILL_GUTTER_OK margin=\(margin) wrap=\(container.widthTracksTextView)")
        }

        private static func verifyPayloadZoom(in window: NSWindow, store: WorkbenchStore)
            async throws
        {
            func editor() -> NSTextView? {
                find("rill.payload.text", in: window.contentView, as: NSTextView.self)
            }
            guard let original = store.selected, original.contentType == "application/json",
                original.body.first == "{", let text = editor(), text.string == original.body,
                let baseSize = text.font?.pointSize, window.makeFirstResponder(text)
            else { throw fail("missing JSON payload editor") }

            // Make a real, undoable edit. The selection spans multiple UTF-16 code units.
            text.breakUndoCoalescing()
            let rows = String(repeating: "  {\"customer\": 123, \"active\": true},\n", count: 512)
            let addition = "\"rows\":[\n" + rows + "  {\"note\":\"Café ☕️\"},\n" + rows + "  {}],\n"
            text.insertText(addition, replacementRange: NSRange(location: 1, length: 0))
            text.breakUndoCoalescing()
            try await Task.sleep(for: .milliseconds(100))
            let range = (text.string as NSString).range(of: "Café ☕️")
            guard range.location != NSNotFound, let draft = store.selected,
                draft.body == text.string
            else { throw fail("payload edit was not applied") }
            text.setSelectedRange(range)
            text.centerSelectionInVisibleArea(nil)
            let responseZoom = preferences.integer(forKey: "responseZoomPercent")
            let editorSize = preferences.double(forKey: "editorFontSize")
            for (action, percent) in [("in", 110), ("out", 100), ("out", 90), ("reset", 100)] {
                try await click("payload.zoom." + action, in: window)
                guard editor() === text, text.selectedRange() == range,
                    text.string.utf8.elementsEqual(draft.body.utf8), store.selected == draft
                else { throw fail("payload zoom changed the draft or selection") }
                guard let layout = text.layoutManager, let container = text.textContainer,
                    layout.boundingRect(
                        forGlyphRange: layout.glyphRange(
                            forCharacterRange: range, actualCharacterRange: nil),
                        in: container
                    ).intersects(text.visibleRect)
                else { throw fail("payload zoom lost reading position") }
                let expected = baseSize * CGFloat(percent) / 100
                guard let font = text.font, abs(font.pointSize - expected) < 0.01,
                    preferences.integer(forKey: "payloadZoomPercent") == percent,
                    preferences.integer(forKey: "responseZoomPercent") == responseZoom,
                    preferences.double(forKey: "editorFontSize") == editorSize
                else { throw fail("payload zoom at \(percent)%") }
            }
            guard window.makeFirstResponder(text), let undo = text.undoManager, undo.canUndo else {
                throw fail("payload zoom lost undo history")
            }
            undo.undo()
            try await Task.sleep(for: .milliseconds(100))
            guard text.string == original.body, store.selected == original else {
                throw fail("undo after payload zoom")
            }
            print("RILL_PAYLOAD_ZOOM_OK selection=1 undo=1")
        }

        static func verifyControlClicks(in window: NSWindow, store: WorkbenchStore) async throws
            -> NSWindow
        {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(270))
            for title in [
                "Headers", "Body", "GraphQL", "Auth", "Checks", "Workflow", "Parameters", "Body",
            ] {
                try await click(
                    "tab." + title, in: window, trailing: title == "Headers" || title == "Auth")
                guard find("tab." + title, in: window.contentView)?.selected == true else {
                    throw fail("padding missed \(title)")
                }
            }
            print("RILL_TAB_PADDING_OK clicks=8")
            try await verifyPayloadZoom(in: window, store: store)
            try await click("picker.Content type", in: window)
            let panel = try dropdown("Content type", in: window)
            try await key("\u{f701}", 125, in: panel)
            try await key("\r", 36, in: panel)
            guard store.selected?.contentType == "text/plain" else { throw fail("arrow selection") }
            try await Task.sleep(for: .milliseconds(220))
            guard !panel.isVisible else { throw fail("Content type remained after Return") }
            try await click("picker.Content type", in: window)
            let contentType = try dropdown("Content type", in: window)
            try await click("choice.JSON", in: contentType, trailing: true)
            guard store.selected?.contentType == "application/json" else {
                throw fail("row padding")
            }
            guard !contentType.isVisible else { throw fail("Content type remained after click") }
            try await click("picker.Preview format", in: window)
            let preview = try dropdown("Preview format", in: window)
            guard find("choice.Summary", in: preview.contentView)?.selected == true else {
                throw fail("optional selection")
            }
            // Move past the first screen of choices and confirm the new selection on re-open.
            try await key("r", 15, in: preview)
            try await key("u", 32, in: preview)
            // Allow the lazy list to realize the newly scrolled row on a busy desktop.
            for _ in 0..<20 {
                if find("choice.Rust reqwest", in: preview.contentView) != nil { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            guard find("choice.Rust reqwest", in: preview.contentView) != nil else {
                throw fail("type to select below the fold")
            }
            try await key("\r", 36, in: preview)
            try await Task.sleep(for: .milliseconds(220))
            guard !preview.isVisible else { throw fail("Preview format remained after Return") }
            try await click("picker.Preview format", in: window)
            let reopened = try dropdown("Preview format", in: window)
            guard find("choice.Rust reqwest", in: reopened.contentView)?.selected == true else {
                throw fail("scroll to selection")
            }
            try await key("\u{1b}", 53, in: reopened)
            try await Task.sleep(for: .milliseconds(220))
            guard !reopened.isVisible else { throw fail("Escape") }
            // Keep the actual panels. A detached window can still draw over another tab.
            let draft = store.selected?.body
            try await click("picker.Body type", in: window)
            let first = try dropdown("Body type", in: window)
            try await click("choice.None", in: first)
            guard store.selected?.bodyMode == RequestBodyMode.none, !first.isVisible else {
                throw fail("Body type did not dismiss after choosing None")
            }
            try await click("picker.Body type", in: window)
            let second = try dropdown("Body type", in: window)
            try await click("choice.Raw text", in: second)
            guard store.selected?.bodyMode == .text, store.selected?.body == draft else {
                throw fail("restore raw text draft")
            }
            try await click("tab.Parameters", in: window)
            guard find("tab.Parameters", in: window.contentView)?.selected == true,
                !first.isVisible, !second.isVisible
            else { throw fail("Body type remained over Parameters") }
            try await click("tab.Body", in: window)
            print("RILL_DROPDOWN_DISMISSAL_OK return=2 pointer=3 tab=1")
            print("RILL_DROPDOWN_OK arrow=1 pointer=1 optional=1 typeahead=1 scroll=1 escape=1")
            try await click("picker.Body type", in: window)
            return try dropdown("Body type", in: window)
        }
    }
#endif
