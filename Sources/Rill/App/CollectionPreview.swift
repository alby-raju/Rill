#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static func verifyCollectionActions(in window: NSWindow, store: WorkbenchStore) async throws
            -> NSWindow
        {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            let group = RequestCollection(name: "Customers")
            let other = RequestCollection(name: "Orders")
            store.workspace.collections = [group, other]
            store.workspace.requests[0].collectionID = group.id
            let original = store.workspace.requests[0]
            try await Task.sleep(for: .milliseconds(350))
            guard store.selected == original,
                find("sidebar." + original.id.uuidString, in: window.contentView)?.selected == true
            else { throw fail("grouping lost the active request or its sidebar highlight") }
            try await verifyCollectionClicks(group, request: original, in: window, store: store)

            // Secondary-click the empty trailing space while a request is selected.
            guard let row = find("collection.Customers", in: window.contentView) else {
                throw fail("missing collection row")
            }
            let probe = CollectionMenuProbe()
            NotificationCenter.default.addObserver(
                probe, selector: #selector(CollectionMenuProbe.opened(_:)),
                name: NSMenu.didBeginTrackingNotification, object: nil)
            defer { NotificationCenter.default.removeObserver(probe) }
            try await sidebarClick(row, secondary: true, in: window)
            guard probe.titles.contains("Rename and edit…"),
                probe.titles.contains("Move collection down")
            else { throw fail("wrong context menu: \(probe.titles)") }

            func choose(_ index: Int) async throws {
                guard let button = find("collectionActions.Customers", in: window.contentView)
                else { throw fail("missing collection actions button") }
                // Regain focus after the native context menu, just as for a row click.
                try await sidebarClick(button, x: button.bounds.midX, in: window)
                let panel = try dropdown("collectionActions.Customers", in: window, actions: true)
                for _ in 0..<index { try await key("\u{f701}", 125, in: panel) }
                try await key("\r", 36, in: panel)
                try await Task.sleep(for: .milliseconds(260))
            }
            try await choose(5)  // The first row skips disabled Move up.
            guard store.workspace.collections == [other, group],
                store.handleCollectionDrop(
                    ["rill.collection." + group.id.uuidString], on: other.id),
                store.workspace.collections == [group, other]
            else { throw fail("menu or drop reorder") }
            try await Task.sleep(for: .milliseconds(200))
            try await choose(3)
            guard let editor = window.attachedSheet,
                let field = editor.firstResponder as? NSTextView
            else { throw fail("rename focus") }
            field.selectAll(nil)
            field.insertText("Customer API", replacementRange: field.selectedRange())
            try await click("collectionEdit.save", in: editor)
            guard store.workspace.collections.first?.name == "Customer API",
                store.workspace.collections.first?.id == group.id,
                store.workspace.requests == [original]
            else { throw fail("collection rename") }
            try await click("newRequest", in: window)
            guard let cancelled = window.attachedSheet else { throw fail("request chooser") }
            try await click("template.JSON POST", in: cancelled)
            try await click("dialog.close", in: cancelled)
            guard window.attachedSheet == nil, store.workspace.requests == [original] else {
                throw fail("closing the request chooser must discard the template selection")
            }
            try await click("newRequest", in: window)
            guard let chooser = window.attachedSheet else { throw fail("request chooser") }
            try await click("picker.Collection", in: chooser)
            let destinations = try dropdown("Collection", in: chooser)
            guard find("choice.Customer API", in: destinations.contentView)?.selected == true else {
                throw fail("default request destination")
            }
            try await click("choice.Orders", in: destinations)
            try await click("template.JSON POST", in: chooser)
            guard find("template.JSON POST", in: chooser.contentView)?.selected == true,
                store.workspace.requests == [original], window.attachedSheet === chooser
            else { throw fail("template selection must wait for Create Request") }
            try await click("template.create", in: chooser)
            guard store.selected?.collectionID == other.id,
                store.selected?.method == .POST, store.selected?.body.isEmpty == false,
                store.workspace.requests.count == 2
            else { throw fail("template destination or content") }
            try await verifyRequestRename(original, probe: probe, in: window, store: store)
            try await verifyBulkRequestActions(probe: probe, in: window, store: store)
            try await verifyBulkCollectionDeletion(probe: probe, in: window, store: store)
            print(
                "RILL_COLLECTION_ACTIONS_OK context=1 keyboard=1 move=1 drop=1 rename=1 template=1 destination=1"
            )
            try await click("newRequest", in: window)
            guard let reopened = window.attachedSheet else { throw fail("reopen request chooser") }
            return reopened
        }

        private static func verifyBulkCollectionDeletion(
            probe: CollectionMenuProbe, in window: NSWindow, store: WorkbenchStore
        )
            async throws
        {
            let before = store.workspace
            guard let list = find("sidebar.list", in: window.contentView),
                let first = find("collection.Orders", in: window.contentView)
            else {
                throw fail("missing Orders")
            }
            let height = list.bounds.height
            try await sidebarClick(first, x: 72, in: window)
            guard let second = find("collection.New group", in: window.contentView) else {
                throw fail("missing New group")
            }
            try await sidebarClick(second, x: 72, modifiers: .command, in: window)
            try verifySelectionHeight(height, in: window)
            for action in ["cancel", "accept"] {
                guard let row = find("collection.New group", in: window.contentView), row.selected
                else {
                    throw fail("missing selected collection for context menu")
                }
                probe.action = "Delete collections…"
                try await sidebarClick(row, secondary: true, x: 72, in: window)
                probe.action = nil
                guard probe.titles.contains("Delete collections…") else {
                    throw fail("missing bulk delete in collection context menu")
                }
                try await Task.sleep(for: .milliseconds(400))
                guard let sheet = window.attachedSheet,
                    let deletion = store.deletion,
                    deletion.collectionIDs == Set(before.collections.dropFirst().map(\.id)),
                    Set(deletion.requestIDs) == Set(before.requests.map(\.id))
                else { throw fail("bulk collection review") }
                try await activateSidebarWindow(sheet)
                try await click("confirmation." + action, in: sheet)
                for _ in 0..<40 where window.attachedSheet != nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard window.attachedSheet == nil else {
                    throw fail("bulk collection confirmation did not dismiss on \(action)")
                }
                if action == "cancel", store.workspace != before {
                    throw fail("bulk cancel mutated workspace")
                }
            }
            guard store.workspace.collections == Array(before.collections.prefix(1)),
                store.workspace.requests.isEmpty,
                store.editor.openTabs.allSatisfy({
                    store.editor.collectionTab($0, in: store.workspace) != nil
                })
            else { throw fail("bulk collection cleanup") }
            print("RILL_COLLECTION_DELETE_OK")
        }

        private static func verifyCollectionClicks(
            _ group: RequestCollection, request: RequestDraft, in window: NSWindow,
            store: WorkbenchStore
        ) async throws {
            func row(_ name: String) throws -> NSView {
                guard let view = find("collection." + name, in: window.contentView)
                else { throw fail("missing sidebar collection") }
                return view
            }
            func requestRow() throws -> NSView {
                guard let view = find("sidebar." + request.id.uuidString, in: window.contentView)
                else { throw fail("missing sidebar request") }
                return view
            }
            func replace(_ old: String, with name: String) async throws {
                try await activateSidebarWindow(window)
                guard find("collection.renaming", in: window.contentView) != nil,
                    let field = window.firstResponder as? NSTextView, field.isFieldEditor,
                    field.string == old, field.selectedRange().length == old.utf16.count
                else {
                    let responder =
                        window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
                    throw fail(
                        "collection rename selection (key=\(window.isKeyWindow), responder=\(responder))"
                    )
                }
                field.insertText(name, replacementRange: field.selectedRange())
            }

            // The disclosure and action buttons are independent of row selection.
            try await sidebarClick(row(group.name), x: 10, in: window)
            guard store.selected == request,
                find("sidebar." + request.id.uuidString, in: window.contentView) == nil
            else { throw fail("collapse without opening collection") }
            try await sidebarClick(row(group.name), x: 72, in: window)
            guard let tab = store.selection,
                store.editor.collectionTab(tab, in: store.workspace)?.id == group.id,
                find("collection.filter", in: window.contentView) != nil,
                find("sidebar." + request.id.uuidString, in: window.contentView) == nil
            else { throw fail("single click on collapsed collection") }
            try await sidebarClick(row(group.name), x: 10, in: window)
            try await sidebarClick(requestRow(), in: window)
            guard store.selected == request else { throw fail("open collection member") }
            try await sidebarClick(row(group.name), count: 2, in: window)
            try await replace(group.name, with: "Discard")
            try await key("\u{1b}", 53, in: window)
            guard store.selection == tab, store.workspace.collections.first == group
            else { throw fail("cancel collection rename or reuse collection tab") }
            try await sidebarClick(row(group.name), in: window)
            try await key("\r", 36, in: window)
            try await replace(group.name, with: "  Shop  ")
            try await key("\r", 36, in: window)
            guard store.editor.collectionTab(tab, in: store.workspace)?.name == "Shop",
                store.workspace.requests == [request]
            else { throw fail("keyboard collection rename") }
            try await sidebarClick(row("Shop"), count: 2, x: 56, in: window)
            try await replace("Shop", with: group.name)
            try await sidebarClick(requestRow(), in: window)
            guard store.selected == request, store.workspace.collections.first == group,
                store.workspace.requests == [request]
            else { throw fail("save collection rename on focus loss") }
            print("RILL_COLLECTION_ROW_OK disclosure single double keyboard escape blur")
        }

        // The preview can lose activation between synthetic events, especially
        // during menu tracking. Restore only the window. The app must acquire the
        // field editor and select the correct text without help from the test.
        private static func activateSidebarWindow(_ window: NSWindow) async throws {
            guard !window.isKeyWindow || !NSApp.isActive else { return }
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            for _ in 0..<20 where !window.isKeyWindow || !NSApp.isActive {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard window.isKeyWindow, NSApp.isActive else {
                throw fail("sidebar preview window did not regain focus")
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        static func sidebarClick(
            _ row: NSView, secondary: Bool = false, count: Int = 1,
            x: CGFloat? = nil, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow
        ) async throws {
            try await activateSidebarWindow(window)
            let point = row.convert(
                NSPoint(x: x ?? (row.bounds.maxX - 36), y: row.bounds.midY), to: nil)
            let events: [NSEvent.EventType] =
                secondary ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
            for click in 1...count {
                for type in events {
                    guard
                        let event = NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: modifiers,
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber,
                            context: nil, eventNumber: 1, clickCount: click, pressure: 1)
                    else { throw fail("sidebar click") }
                    if secondary {
                        window.sendEvent(event)
                    } else {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(320))
        }

        private static func verifySidebarIndentation(
            in window: NSWindow, collection: String, child: UUID, unfiled: UUID
        ) async throws {
            func frame(_ name: String) -> NSRect? {
                guard let probe = find(name, in: window.contentView) else { return nil }
                return probe.convert(probe.bounds, to: nil)
            }
            func matches(_ id: UUID, inset: CGFloat, parent: NSRect) -> Bool {
                guard let row = frame("sidebar." + id.uuidString),
                    let method = frame("sidebar.method." + id.uuidString)
                else { return false }
                return abs(row.minX - parent.minX) <= 1 && abs(row.maxX - parent.maxX) <= 1
                    && abs(method.minX - row.minX - inset) <= 1
            }
            // Wait for List to move the originals while the copies stay in their collection.
            for _ in 0..<30 {
                if let parent = frame("collection." + collection),
                    matches(child, inset: 24, parent: parent),
                    matches(unfiled, inset: 0, parent: parent)
                {
                    print("RILL_SIDEBAR_INDENT_OK child=24 unfiled=0 fullWidth=1")
                    return
                }
                try await Task.sleep(for: .milliseconds(40))
            }
            throw fail("sidebar indentation or full-width request row")
        }

        // Multi-select must not push up the bottom of the list or obscure its last row.
        private static func verifySelectionHeight(_ height: CGFloat, in window: NSWindow) throws {
            guard let list = find("sidebar.list", in: window.contentView),
                height > 0, abs(list.bounds.height - height) <= 1
            else { throw fail("sidebar height changed during multi-selection") }
            print("RILL_SELECTION_HEIGHT_OK")
        }

        private static func verifyBulkRequestActions(
            probe: CollectionMenuProbe, in window: NSWindow, store: WorkbenchStore
        ) async throws {
            let ids = store.workspace.requests.map(\.id)
            guard ids.count == 2, let destination = store.workspace.collections.first,
                let list = find("sidebar.list", in: window.contentView),
                let row = find("sidebar." + ids[0].uuidString, in: window.contentView)
            else { throw fail("bulk request setup") }
            let height = list.bounds.height
            try await sidebarClick(row, modifiers: .command, in: window)
            try verifySelectionHeight(height, in: window)
            guard store.selectedRequestRows == Set(ids),
                let selected = find("sidebar." + ids[1].uuidString, in: window.contentView),
                selected.selected
            else { throw fail("Command-click across collections") }
            let lifted = store.sidebarDragValue(for: .request(ids[1]))
            guard SidebarRequestDrag.ids(in: [lifted], generation: store.syncGeneration) == ids,
                lifted == store.sidebarDragValue(for: .request(ids[0]))
            else { throw fail("dragging a selection must preserve visible order") }
            probe.action = "Copy to collection…"
            try await sidebarClick(selected, secondary: true, in: window)
            probe.action = nil
            guard probe.titles.contains("Delete requests…"),
                probe.titles.contains("Duplicate requests"),
                probe.titles.contains("Move to collection…"), let sheet = window.attachedSheet
            else { throw fail("bulk request context menu") }
            try await click("transfer.new", in: sheet)
            guard let field = sheet.firstResponder as? NSTextView else {
                throw fail("new destination name focus")
            }
            field.insertText("New group", replacementRange: field.selectedRange())
            // Let SwiftUI propagate the first keystroke to the disabled Apply button.
            for _ in 0..<40 where find("transfer.apply", in: sheet.contentView)?.selected != true {
                try await Task.sleep(for: .milliseconds(25))
            }
            guard find("transfer.apply", in: sheet.contentView)?.selected == true else {
                throw fail("new destination did not enable transfer")
            }
            try await click("transfer.apply", in: sheet)
            guard let created = store.workspace.collections.last, created.name == "New group",
                store.workspace.requests.filter({ $0.collectionID == created.id }).count == 2
            else {
                throw fail(
                    "bulk copy to new collection (\(store.workspace.collections.count) groups, \(store.workspace.requests.count) requests, visible sheet \(window.attachedSheet != nil))"
                )
            }
            let copies = store.workspace.requests.filter { $0.collectionID == created.id }.map(\.id)

            guard !store.handleRequestDrop([lifted], to: nil) else {
                throw fail("accepted a drag from before the copy")
            }
            // Exercise both delivery shapes, including a drag started from the second row.
            let drag = SidebarRequestDrag(ids: ids, generation: store.syncGeneration)
            let payload = drag.value(for: ids[1])
            guard store.handleRequestDrop([payload], to: nil),
                store.workspace.requests.filter({ $0.collectionID == nil }).map(\.id) == ids,
                !store.handleCollectionDrop([payload], on: destination.id)
            else { throw fail("bulk unfiled drop or stale drag") }
            try await verifySidebarIndentation(
                in: window, collection: created.name, child: copies[0], unfiled: ids[0])
            let fresh = SidebarRequestDrag(ids: ids, generation: store.syncGeneration)
            guard store.handleCollectionDrop(ids.map { fresh.value(for: $0) }, on: created.id),
                store.workspace.requests.filter({ $0.collectionID == created.id }).map(\.id)
                    == copies + ids
            else { throw fail("bulk collection drop") }
            // The active tab can outlive its sidebar selection after filtering.
            store.selectedRequestRows = Set(copies)
            store.reorderSelected(1)
            guard store.workspace.requests.map(\.id) == [ids[0]] + copies + [ids[1]] else {
                throw fail("keyboard reorder must follow the visible selection")
            }
            let snapshot = store.workspace
            do {
                try store.transferRequests(ids + [UUID()], toNewCollection: "Invalid", copy: false)
                throw fail("invalid transfer accepted")
            } catch EditingError.missingItem {}
            guard store.workspace == snapshot else { throw fail("partial new collection transfer") }
            print(
                "RILL_BULK_ACTIONS_OK command-click context copy new-collection unfiled drop stale")
        }

        static func previewRequestRename(in window: NSWindow, store: WorkbenchStore) async throws {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            guard let request = store.selected,
                let row = find("sidebar." + request.id.uuidString, in: window.contentView)
            else { throw fail("missing sample request") }
            try await sidebarClick(row, count: 2, in: window)
            guard let field = window.firstResponder as? NSTextView, field.isFieldEditor,
                field.string == request.name,
                field.selectedRange().length == request.name.utf16.count
            else { throw fail("request name was not ready to replace") }
            print("RILL_INLINE_RENAME_OK")
        }

        private static func verifyRequestRename(
            _ original: RequestDraft, probe: CollectionMenuProbe, in window: NSWindow,
            store: WorkbenchStore
        ) async throws {
            guard let active = store.selected else { throw fail("new request selection") }
            func row() throws -> NSView {
                guard let view = find("sidebar." + original.id.uuidString, in: window.contentView)
                else { throw fail("missing request row") }
                return view
            }
            func replace(_ old: String, with name: String, via action: String) async throws {
                try await activateSidebarWindow(window)
                guard find("request.renaming", in: window.contentView) != nil else {
                    throw fail("missing request editor via \(action)")
                }
                guard let field = window.firstResponder as? NSTextView,
                    field.isFieldEditor, field.string == old
                else {
                    let responder = window.firstResponder
                    let text = (responder as? NSTextView)?.string ?? ""
                    throw fail(
                        "request rename focus via \(action) (\(type(of: responder)), \(text.count) chars, expected \(old.count))"
                    )
                }
                guard field.selectedRange().length == old.utf16.count else {
                    throw fail("request name was not ready to replace via \(action)")
                }
                field.insertText(name, replacementRange: field.selectedRange())
            }
            probe.action = "Rename request"
            try await sidebarClick(row(), secondary: true, in: window)
            probe.action = nil
            guard probe.titles.contains("Rename request") else { throw fail("request menu") }
            var renamed = original
            renamed.name = "List customers"
            try await replace(original.name, with: renamed.name, via: "context menu")
            try await key("\r", 36, in: window)
            guard store.workspace.requests == [renamed, active],
                store.selected == active
            else { throw fail("secondary click renamed the wrong request") }

            try await sidebarClick(row(), count: 2, in: window)
            // Go through AppKit, not a retained editor. The very first key
            // should replace the selected name after the double-click.
            guard find("request.renaming", in: window.contentView) != nil else {
                throw fail("missing request editor via double-click")
            }
            try await activateSidebarWindow(window)
            try await key("x", 7, in: window, throughApplication: true)
            guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                editor.string == "x"
            else { throw fail("first key in sidebar rename") }
            try await key("\u{1b}", 53, in: window)
            guard store.selected == renamed, store.deletion == nil else {
                throw fail("cancel request rename")
            }
            try await sidebarClick(row(), in: window)
            try await key("\r", 36, in: window)
            try await replace(renamed.name, with: "  Customers  ", via: "Return")
            try await key("\r", 36, in: window)
            renamed.name = "Customers"
            guard store.selected == renamed else { throw fail("keyboard request rename") }
            try await sidebarClick(row(), count: 2, in: window)
            try await replace(renamed.name, with: "   ", via: "blank name")
            try await key("\r", 36, in: window)
            guard store.selected == renamed else { throw fail("blank request rename") }

            try await sidebarClick(row(), count: 2, in: window)
            try await replace(renamed.name, with: "Customer list", via: "click away")
            guard let anotherRow = find("sidebar." + active.id.uuidString, in: window.contentView)
            else { throw fail("other request row") }
            try await sidebarClick(anotherRow, in: window)
            renamed.name = "Customer list"
            guard store.selected == active, store.workspace.requests == [renamed, active] else {
                throw fail("save request rename on focus loss")
            }
            print(
                "RILL_REQUEST_RENAME_OK context=1 double-click=1 keyboard=1 escape=1 blank=1 blur=1"
            )
        }
    }

    @MainActor private final class CollectionMenuProbe: NSObject {
        var titles = [String]()
        var action: String?
        @objc func opened(_ note: Notification) {
            guard let menu = note.object as? NSMenu else { return }
            perform(
                #selector(inspect(_:)), with: menu, afterDelay: 0.08,
                inModes: [.eventTracking, .default])
        }
        @objc func inspect(_ menu: NSMenu) {
            titles = menu.items.map(\.title)
            if let action, let index = titles.firstIndex(of: action) {
                menu.performActionForItem(at: index)
            }
            menu.cancelTracking()
        }
    }
#endif
