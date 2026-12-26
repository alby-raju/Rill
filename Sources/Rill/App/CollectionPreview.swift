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

            // Secondary-click the empty trailing space while a request is selected.
            guard let row = find("collection.Customers", in: window.contentView) else {
                throw fail("missing collection row")
            }
            let point = row.convert(NSPoint(x: row.bounds.maxX - 36, y: row.bounds.midY), to: nil)
            let probe = CollectionMenuProbe()
            NotificationCenter.default.addObserver(
                probe, selector: #selector(CollectionMenuProbe.opened(_:)),
                name: NSMenu.didBeginTrackingNotification, object: nil)
            defer { NotificationCenter.default.removeObserver(probe) }
            for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                else { throw fail("secondary click") }
                window.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(200))
            guard probe.titles.contains("Rename and edit…"),
                probe.titles.contains("Move collection down")
            else { throw fail("wrong context menu: \(probe.titles)") }

            func choose(_ index: Int) async throws {
                try await click("collectionActions.Customers", in: window)
                let panel = try dropdown("collectionActions.Customers", in: window, actions: true)
                for _ in 0..<index { try await key("\u{f701}", 125, in: panel) }
                try await key("\r", 36, in: panel)
                try await Task.sleep(for: .milliseconds(260))
            }
            try await choose(5)  // The first row skips disabled Move up.
            guard store.workspace.collections == [other, group],
                store.handleCollectionDrop("rill.collection." + group.id.uuidString, on: other.id),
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
            guard let chooser = window.attachedSheet else { throw fail("request chooser") }
            try await click("picker.Collection", in: chooser)
            let destinations = try dropdown("Collection", in: chooser)
            guard find("choice.Customer API", in: destinations.contentView)?.selected == true else {
                throw fail("default request destination")
            }
            try await click("choice.Orders", in: destinations)
            try await click("template.JSON POST", in: chooser)
            guard store.selected?.collectionID == other.id,
                store.selected?.method == .POST, store.selected?.body.isEmpty == false,
                store.workspace.requests.count == 2
            else { throw fail("template destination or content") }
            print(
                "RILL_COLLECTION_ACTIONS_OK context=1 keyboard=1 move=1 drop=1 rename=1 template=1 destination=1"
            )
            try await click("newRequest", in: window)
            guard let reopened = window.attachedSheet else { throw fail("reopen request chooser") }
            return reopened
        }
    }

    @MainActor private final class CollectionMenuProbe: NSObject {
        var titles = [String]()
        @objc func opened(_ note: Notification) {
            guard let menu = note.object as? NSMenu else { return }
            perform(
                #selector(inspect(_:)), with: menu, afterDelay: 0.08,
                inModes: [.eventTracking, .default])
        }
        @objc func inspect(_ menu: NSMenu) {
            titles = menu.items.map(\.title)
            menu.cancelTracking()
        }
    }
#endif
