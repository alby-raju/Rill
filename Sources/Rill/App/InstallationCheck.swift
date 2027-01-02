import RillCore
import SwiftUI

/// The packaged release uses this explicit self-test in an isolated workspace.
@MainActor enum InstallationCheck {
    static var enabled: Bool { CommandLine.arguments.contains("--verify-installation") }
    private static let domain = "app.rill.installation-check." + UUID().uuidString
    static let preferences = UserDefaults(suiteName: domain)!
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "Rill-Installation-Check-" + UUID().uuidString, isDirectory: true)
    static weak var store: WorkbenchStore?

    static func makeStore() -> WorkbenchStore {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            // Use an explicitly empty document and never query user credentials.
            try WorkspaceFile.create(
                Workspace(), at: directory.appendingPathComponent("workspace.json"))
        } catch {
            fputs("Unable to create isolated installation workspace.\n", stderr)
            exit(1)
        }
        let result = WorkbenchStore(storageDirectory: directory, preferences: preferences)
        store = result
        return result
    }

    static func verifyIfRequested() async {
        guard enabled else { return }
        var success = false
        var stage = "window startup"
        do {
            var windowReady: Date?
            for _ in 0..<100 {
                if store?.loading == false,
                    NSApp.windows.contains(where: {
                        $0.isVisible && $0.contentView != nil && $0.canBecomeMain
                    })
                {
                    windowReady = Date()
                    break
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard let ready = windowReady else { throw CocoaError(.coderInvalidValue) }
            stage = "bundled resources"
            try await Task.sleep(for: .milliseconds(800))
            guard let store, !store.loading, store.error == nil,
                let window = NSApplication.shared.windows.first(where: {
                    $0.isVisible && $0.contentView != nil && $0.canBecomeMain
                }),
                let icon = RillResources.url(forResource: "Rill", withExtension: "icns"),
                NSImage(contentsOf: icon) != nil,
                let help = RillResources.url(forResource: "Help", withExtension: "json")
            else { throw CocoaError(.fileReadCorruptFile) }
            let guide = try HelpGuide(data: BoundedFileInput.read(help, limit: 512 * 1024))
            let sections = guide.sections
            guard guide.section("workspace") != nil,
                guide.search("Postman").first?.id == "import", guide.section("contact") != nil
            else { throw CocoaError(.fileReadCorruptFile) }
            for document in RillLegalDocument.allCases {
                _ = try await document.read()
            }
            stage = "initial search shortcut"
            try await checkSearchInput(in: window, store: store, from: .home)
            print("RILL_SEARCH_STARTUP_OK home shortcut typing escape")
            stage = "workspace upgrade and recovery"
            try await checkRecovery(in: directory)
            stage = "mock replay"
            try await checkMocks(in: window, store: store)
            stage = "workbench interaction"
            try await checkWorkbench(in: window, store: store, ready: ready)
            stage = "search input"
            try await checkSearchInput(in: window, store: store, from: .request)
            try await checkSearchInput(in: window, store: store, from: .lostFocus)
            print("RILL_SEARCH_INPUT_OK shortcut overlay typing escape")
            print(
                "RILL_INSTALLATION_OK version=\(RillVersion.number) build=\(RillVersion.build) window=ready icon=loaded help=\(sections.count) recovery=verified"
            )
            success = true
        } catch {
            fputs(
                "Rill installation verification failed: \(stage).\n",
                stderr)
        }
        await store?.mockSessions.stopAll()
        UserDefaults.standard.removePersistentDomain(forName: domain)
        try? FileManager.default.removeItem(at: directory)
        exit(success ? 0 : 1)
    }
}
