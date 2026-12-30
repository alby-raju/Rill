#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        /// Exercise the actual Auth picker and Send button against scripts/tls-fixture.py.
        /// A direct store.send() alone never reproduced the nested SwiftUI event-loop freeze.
        static func verifyInsecureTLSSend(in window: NSWindow, store: WorkbenchStore) async throws {
            guard checkingTools,
                CommandLine.arguments.contains("tls-retry-local")
                    || CommandLine.arguments.contains("tls-http-local"),
                let original = store.selected, original.url == "https://localhost:18750/json",
                original.preHook?.enabled != true
            else { throw fail("missing loopback TLS request") }
            var profile = TLSProfile()
            profile.mode = .insecure
            profile.name = "Test"
            store.workspace.tlsProfiles = [profile]
            // Reproduce the reporter's HTTP POST against a disposable loopback listener.
            let server = MockServer()
            var route = MockRoute()
            route.method = .POST
            route.path = "/health"
            let origin = try await server.start(routes: [route])
            defer { Task { await server.stop() } }
            var plain = RequestDraft()
            plain.id = original.id
            plain.name = "Local health check"
            plain.method = .POST
            plain.url = origin.appendingPathComponent("health").absoluteString
            store.update(plain)
            try await click("tab.Auth", in: window)
            try await click("picker.TLS profile", in: window)
            let menu = try dropdown("TLS profile", in: window)
            try await key("\u{f701}", 125, in: menu)
            try await key("\r", 36, in: menu)
            guard store.selected?.tlsProfileID == profile.id, store.selected?.url == plain.url
            else {
                throw fail("saved insecure profile was not selected")
            }
            try await click("request.send", in: window)
            for _ in 0..<100 where store.running && window.attachedSheet == nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard window.attachedSheet == nil, !store.running, store.response?.status == 200,
                await server.requestCount() == 1
            else { throw fail("HTTP POST unexpectedly prompted or failed") }
            print("RILL_TLS_HTTP_OK picker http-post=1")
            if CommandLine.arguments.contains("tls-http-local") { return }

            var secure = original
            secure.tlsProfileID = profile.id
            store.update(secure)
            var count = store.workspace.history.count
            for action in [
                "confirmation.cancel", "escape", "dialog.close", "cancelTask",
                "confirmation.accept", "cancelTask", "confirmation.cancel",
            ] {
                let previous = store.response?.id
                try await click("request.send", in: window)
                for _ in 0..<100 where window.attachedSheet == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard let sheet = window.attachedSheet, store.running,
                    store.response?.id == previous,
                    NSApp.modalWindow == nil, store.workspace.history.count == count
                else { throw fail("missing nonblocking Send confirmation") }
                try verifyDialog(sheet)
                switch action {
                case "escape": try await key("\u{1b}", 53, in: sheet)
                case "cancelTask": store.cancel()
                default: try await click(action, in: sheet)
                }
                for _ in 0..<100
                where store.running || window.attachedSheet != nil || !window.isKeyWindow {
                    try await Task.sleep(for: .milliseconds(50))
                }
                let accepted = action == "confirmation.accept"
                if accepted { count += 1 }
                guard window.isKeyWindow, window.attachedSheet == nil, !store.running,
                    store.selected?.tlsProfileID == profile.id, store.error == nil,
                    find("request.send", in: window.contentView) != nil,
                    store.workspace.history.count == count,
                    accepted ? store.response?.status == 200 : store.response?.id == previous
                else { throw fail("Send confirmation failed for " + action) }
            }
            if CommandLine.arguments.contains("--ui-fixture-ca") {
                try await verifySavedTrust(in: window, store: store, original: original)
            }
            print(
                "RILL_TLS_SEND_OK picker http-post=1 cancel escape close task-cancel focus https=1 retained"
            )
        }

        static func verifySavedTrust(
            in window: NSWindow, store: WorkbenchStore, original: RequestDraft
        ) async throws {
            guard checkingTools, !store.allowsLocalSpaces,
                original.url == "https://localhost:18750/json"
            else { throw fail("expected isolated TLS fixture") }
            if let index = CommandLine.arguments.firstIndex(of: "--ui-fixture-ca"),
                CommandLine.arguments.indices.contains(index + 1),
                let certificate = Data(base64Encoded: CommandLine.arguments[index + 1])
            {
                store.update(original)
                try await click("request.send", in: window)
                for _ in 0..<100 where window.attachedSheet == nil || store.running {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard let sheet = window.attachedSheet, let retry = store.certificateRetry else {
                    throw fail("missing profile setup")
                }
                try await click("certificate.setup", in: sheet)
                var trust = TLSProfile()
                trust.name = "Local test CA"
                trust.mode = .custom
                trust.includeSystemRoots = false
                trust.anchors = [try TLSProfiles.certificateData(certificate)]
                try store.applyTrustProfile(trust, to: retry)
                for _ in 0..<100 where window.attachedSheet != nil || !window.isKeyWindow {
                    try await Task.sleep(for: .milliseconds(50))
                }
                for _ in 0..<2 {
                    let before = store.workspace.history.count
                    try await click("request.send", in: window)
                    for _ in 0..<100 where store.running && window.attachedSheet == nil {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    guard !store.running, window.attachedSheet == nil,
                        store.selected?.tlsProfileID == trust.id,
                        store.response?.status == 200, store.workspace.history.count == before + 1
                    else {
                        throw fail(
                            "saved trust did not allow an independently verified repeat send")
                    }
                }
                print("RILL_TLS_CUSTOM_TRUST_OK verified=2")
            } else {
                throw fail("expected public fixture CA")
            }
        }
    }
#endif
