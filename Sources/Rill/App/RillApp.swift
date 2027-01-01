import Combine
import RillCore
import SwiftUI

// Explicit type alias avoids macro/type name ambiguity in newer SDKs.
typealias ViewState<Value> = SwiftUI.State<Value>

@main struct RillApp: App {
    @NSApplicationDelegateAdaptor(RillAppDelegate.self) private var delegate
    @StateObject private var discovery = ReleaseDiscovery()
    @StateObject private var focus = WorkbenchFocus.shared
    @AppStorage("appearance", store: RillPreview.preferences) private var appearance = "system"
    @StateObject private var colors = RillAppearance()
    var body: some Scene {
        WindowGroup(id: "workbench") {
            WorkbenchWindow(
                delegate: delegate, discovery: discovery, colors: colors, appearance: $appearance)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 920)
        .onChange(of: appearance, initial: true) { _, value in colors.apply(value) }
        .commands {
            WorkbenchCommands(focused: focus.current, discovery: discovery)
        }

        Window("About Rill", id: "about-rill") {
            RillAboutView().environment(\.colorScheme, colors.scheme)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()
    }
}

/// AppKit text editors and popovers can move first responder outside SwiftUI's focus
/// tree. Keep menu commands tied to the actual key window, including when Settings closes.
@MainActor private final class WorkbenchFocus: ObservableObject {
    static let shared = WorkbenchFocus()
    private weak var owner: NSWindow?
    @Published private var spaces: LocalSpaces?
    private var changes: AnyCancellable?

    var current: LocalSpaces? {
        // In-window search is modal, just like a sheet with its own key window.
        guard owner?.isKeyWindow == true, spaces?.store.showPalette != true else { return nil }
        return spaces
    }

    func activate(_ window: NSWindow?, spaces: LocalSpaces?) {
        guard owner !== window || self.spaces !== spaces else { return }
        owner = window
        self.spaces = spaces
        changes = spaces?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }
}

private struct WorkbenchAnchor: NSViewRepresentable {
    let spaces: LocalSpaces

    final class Anchor: NSView {
        weak var spaces: LocalSpaces?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(becameKey),
                name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(
                self, selector: #selector(resignedKey),
                name: NSWindow.didResignKeyNotification, object: window)
            if window.isKeyWindow { becameKey() }
        }
        @objc private func becameKey() {
            Task { @MainActor [weak self] in
                guard let self, let window, window.isKeyWindow else { return }
                WorkbenchFocus.shared.activate(window, spaces: spaces)
            }
        }
        @objc private func resignedKey() {
            WorkbenchFocus.shared.activate(nil, spaces: nil)
        }
    }
    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.spaces = spaces
        return view
    }
    func updateNSView(_ view: Anchor, context: Context) { view.spaces = spaces }
}

private struct WorkbenchCommands: Commands {
    @SwiftUI.Environment(\.openWindow) private var openWindow
    let focused: LocalSpaces?
    @ObservedObject var discovery: ReleaseDiscovery
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                guard let store = WorkbenchFocus.shared.current?.store, !store.loading,
                    !store.closing
                else { return }
                store.settingsSection = .general
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .appInfo) {
            Button("About Rill") { openWindow(id: "about-rill") }
            Button("Copy Rill version · " + RillUpdates.currentTag) {
                MessageClipboard.copy(RillUpdates.currentTag + " (" + RillVersion.build + ")")
            }
            Button(
                discovery.menuTitle
            ) {
                focused?.store.showUpdates = true
                Task { await discovery.check() }
            }.disabled(focused == nil)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "workbench") }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(InstallationCheck.enabled || RillPreview.isRendering)
            if let store = focused?.store {
                Group {
                    Button("New Request") { store.newRequest() }.keyboardShortcut("n")
                    Button("Draft from Description…") { store.showSuggestion = true }
                        .keyboardShortcut("i").disabled(!store.canEdit)
                    Button("Account Sync…") { store.showAccount = true }
                        .disabled(
                            !store.allowsLocalSpaces || !store.isPrimaryWindow || !store.canEdit)
                    Button("New Collection") { store.newCollection() }.keyboardShortcut(
                        "n", modifiers: [.command, .shift])
                    Divider()
                    Menu("Import Requests and Collections") {
                        Button("cURL / HTTPie / HAR…") { store.showCommandImport = true }
                        Divider()
                        Button("Bruno File / Folder / ZIP…") { store.importForeign(.bruno) }
                        Button("HTTPie Desktop JSON…") { store.importForeign(.httpieDesktop) }
                        Button("Insomnia JSON / YAML / ZIP…") { store.importForeign(.insomnia) }
                        Button("Postman JSON / ZIP…") { store.importForeign(.postman) }
                        Menu("Paste from Clipboard") {
                            Button("HTTPie Desktop JSON…") { store.pasteForeign(.httpieDesktop) }
                            Button("Insomnia JSON / YAML…") { store.pasteForeign(.insomnia) }
                            Button("Postman JSON…") { store.pasteForeign(.postman) }
                        }
                    }
                    Menu("Export Requests and Collections") {
                        Button("HTTPie Desktop JSON…") { store.exportHTTPie() }
                        Button("Bruno Bundle…") { store.exportInterchange("Bruno bundle") }
                        Button("HAR Request…") { store.exportInterchange("HAR request") }.disabled(
                            store.selected == nil)
                        Button("Insomnia Collection…") {
                            store.exportInterchange("Insomnia collection")
                        }
                        Button("Postman Collection…") {
                            store.exportInterchange("Postman collection")
                        }
                        Button("Postman Environment…") {
                            store.exportInterchange("Postman environment")
                        }.disabled(store.environment == nil)
                    }
                }.disabled(store.settingsSection != nil)
            }
        }
        CommandGroup(replacing: .help) {
            if let store = focused?.store {
                Group {
                    Button("Rill Offline Help") { store.showHelp = true }.keyboardShortcut(
                        "?", modifiers: .command)
                    Button("Export Support Diagnostics…") { store.exportDiagnostics() }
                }.disabled(store.settingsSection != nil)
            }
        }
        CommandGroup(replacing: .saveItem) {}
        CommandMenu("Request") {
            if let store = focused?.store {
                if store.settingsSection != nil {
                    Button("Close Settings") { store.closeSettings() }.keyboardShortcut("w")
                } else {
                    Button("Send Request") { store.send() }.keyboardShortcut(
                        .return, modifiers: .command
                    ).disabled(
                        store.agentChatVisible || store.running
                            || !store.canEdit
                            || store.selected == nil
                            || store.composingDescription != nil)
                    Button("Cancel Request") { store.cancel() }.keyboardShortcut(".")
                        .disabled(!store.running)
                    Divider()
                    Menu("Tabs") {
                        Button("New Request Tab") { store.newRequest() }.keyboardShortcut("t")
                        Button("Open Workspace Tab") { store.openSpaceTab() }
                        Button("Previous Tab") { store.cycleTab(-1) }
                            .keyboardShortcut("[", modifiers: [.command, .shift]).disabled(
                                !store.canCycleTabs)
                        Button("Next Tab") { store.cycleTab(1) }
                            .keyboardShortcut("]", modifiers: [.command, .shift]).disabled(
                                !store.canCycleTabs)
                        Button("Reopen Closed Tab") { store.reopenTab() }.keyboardShortcut(
                            "t", modifiers: [.command, .shift])
                        Divider()
                        Button("Close Tab") {
                            if store.agentChatVisible {
                                store.closeAgentChat()
                            } else if let id = store.selection {
                                store.closeTab(id)
                            }
                        }
                        .keyboardShortcut("w")
                        Button("Close Tabs to the Left") {
                            store.closeTabs(.left, relativeTo: store.selection)
                        }.disabled(
                            !store.canEdit
                                || store.editor.tabsToClose(.left, relativeTo: store.selection)
                                    .isEmpty
                        )
                        Button("Close Tabs to the Right") {
                            store.closeTabs(.right, relativeTo: store.selection)
                        }.disabled(
                            !store.canEdit
                                || store.editor.tabsToClose(.right, relativeTo: store.selection)
                                    .isEmpty
                        )
                        Button("Close All Tabs") { store.closeTabs(.all) }.disabled(
                            !store.canEdit || store.editor.openTabs.isEmpty)
                    }
                    Menu("Reorder Request") {
                        Button("Move Request Earlier") { store.reorderSelected(-1) }
                            .keyboardShortcut(
                                .upArrow, modifiers: .option)
                        Button("Move Request Later") { store.reorderSelected(1) }.keyboardShortcut(
                            .downArrow, modifiers: .option)
                    }.disabled(store.selected == nil)
                    Divider()
                    Button("Review Imported Scripts…") { store.showForeignScripts = true }.disabled(
                        store.selected?.foreignScripts?.isEmpty != false)
                    Button("Generate Command…") { store.showCommandExport = true }.disabled(
                        store.selected == nil)
                }
            }
        }
        CommandMenu("Workspace") {
            if let store = focused?.store {
                Group {
                    Button("Workspace tools…") { store.showToolBrowser = true }
                    Button("Search Rill…") { store.showPalette = true }.keyboardShortcut("k")
                        .disabled(!store.workspaceReady)
                    Divider()
                    ForEach(WorkspaceTool.groups) { group in
                        Menu(group.title) {
                            ForEach(group.tools) { tool in
                                Button(tool.title + "…") { tool.open(store) }
                                    .keyboardShortcut(tool.shortcut)
                                    .disabled(!tool.isAvailable(in: store))
                            }
                        }
                    }
                }.disabled(store.settingsSection != nil)
            }
        }
    }
}

/// Each WindowGroup instance owns its focus, chat, reviews and modal state.
private struct WorkbenchWindow: View {
    let delegate: RillAppDelegate
    @ObservedObject var discovery: ReleaseDiscovery
    @ObservedObject var colors: RillAppearance
    @Binding var appearance: String
    @StateObject private var spaces = LocalSpaces()
    private var store: WorkbenchStore { spaces.store }
    private var showingOverlay: Bool { store.settingsSection != nil || store.showPalette }

    var body: some View {
        WorkbenchView().environmentObject(store).environmentObject(spaces)
            #if DEBUG
                .transformEnvironment(\.accessibilityEnabled) { enabled in
                    if RillPreview.checkingWelcome { enabled = true }
                }
            #endif
            .id(ObjectIdentifier(store)).defaultAppStorage(RillPreview.preferences)
            .disabled(showingOverlay || store.peerBusy)
            .accessibilityHidden(showingOverlay)
            .overlay {
                if store.settingsSection != nil {
                    RillSettingsView(appearance: $appearance)
                        .environmentObject(store)
                } else if store.showPalette {
                    GlobalSearch().environmentObject(store)
                }
            }
            .rillWindowChrome(expanded: store.agentChatExpanded, settings: showingOverlay)
            .onAppear {
                delegate.register(spaces)
                delegate.updates = discovery
                if let url = RillResources.url(forResource: "Rill", withExtension: "icns") {
                    NSApplication.shared.applicationIconImage = NSImage(contentsOf: url)
                }
            }
            .onChange(of: ObjectIdentifier(store)) { _, _ in
                delegate.register(spaces)
            }
            .onDisappear { [store] in
                if spaces.store === store { delegate.close(spaces) }
            }
            .task(id: store.isPrimaryWindow ? ObjectIdentifier(store) : nil) {
                if store.isPrimaryWindow && store.allowsLocalSpaces {
                    await store.accountSync.monitor(store)
                }
            }
            .onReceive(store.accountSync.$requiresUpdate) { _ in
                delegate.refreshUpdateRequirement()
            }
            .sheet(
                isPresented: Binding(get: { store.showAccount }, set: { store.showAccount = $0 })
            ) {
                AccountSyncView(controller: store.accountSync).environmentObject(store)
            }
            .sheet(
                isPresented: Binding(
                    get: { store.showSuggestion }, set: { store.showSuggestion = $0 })
            ) {
                RequestSuggestionView().environmentObject(store)
            }
            .sheet(
                isPresented: Binding(get: { store.showUpdates }, set: { store.showUpdates = $0 })
            ) {
                RillUpdateView(discovery: discovery)
            }
            .task { await discovery.confirmInstallation() }
            .task(id: discovery.automatic) { await discovery.schedule() }
            #if DEBUG
                .background(AppearanceProbe(.workbench))
            #endif
            .environment(\.colorScheme, colors.scheme)
            .task {
                await InstallationCheck.verifyIfRequested()
                await RillPreview.captureIfRequested()
            }
            .frame(minWidth: 1050, minHeight: 700)
            .background(WorkbenchAnchor(spaces: spaces))
    }
}

/// AppKit owns the override so new windows, sheets and split-pane hosts all inherit it.
/// Publish the resolved scheme to SwiftUI even when switching back to System.
@MainActor final class RillAppearance: ObservableObject {
    @Published private(set) var scheme: ColorScheme = .light

    init() {
        NSApplication.shared.publisher(for: \.effectiveAppearance)
            .map { appearance -> ColorScheme in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            }
            .removeDuplicates()
            .assign(to: &$scheme)
    }

    func apply(_ preference: String) {
        let override =
            RillPreview.scheme
            ?? (preference == "dark" ? .dark : preference == "light" ? .light : nil)
        NSApplication.shared.appearance = override.flatMap {
            NSAppearance(named: $0 == .dark ? .darkAqua : .aqua)
        }
    }
}

@MainActor final class RillAppDelegate: NSObject, NSApplicationDelegate {
    private let windows = NSHashTable<LocalSpaces>.weakObjects()
    private var finishing: [ObjectIdentifier: WorkbenchStore] = [:]
    func register(_ spaces: LocalSpaces) { windows.add(spaces) }
    func refreshUpdateRequirement() {
        Task { @MainActor in
            let required = windows.allObjects.contains {
                $0.store.isPrimaryWindow && $0.store.accountSync.requiresUpdate
            }
            if updates?.syncRequired != required { updates?.syncRequired = required }
        }
    }
    func close(_ spaces: LocalSpaces) {
        let store = spaces.store
        guard !store.closing else { return }
        windows.remove(spaces)
        store.beginWindowClose()
        let id = ObjectIdentifier(store)
        finishing[id] = store
        Task { [weak self] in
            await store.finishWindowClose { self?.finishing[id] = nil }
            self?.refreshUpdateRequirement()
        }
    }
    weak var updates: ReleaseDiscovery?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let visible = windows.allObjects.map(\.store)
        let stores = visible + Array(finishing.values)
        guard !stores.isEmpty || updates?.staged != nil || updates?.worker != nil else {
            return .terminateNow
        }
        if let store = stores.first(where: { $0.importing || $0.loading }) {
            updates?.cancelRestart()
            store.error = "Wait for the workspace operation to finish before quitting."
            return .terminateCancel
        }
        for store in stores {
            store.cancelOAuth()
            store.closing = true
            store.finishRecovery(.cancel)
            store.agentChat.stop()
            store.cancel()
        }
        Task {
            var saved = true
            for store in stores {
                if !(await store.savePendingChanges()) { saved = false }
            }
            if saved {
                for store in stores { await store.stopLocalListeners() }
                let ready = await updates?.finishAtCleanQuit() ?? true
                if !ready { for store in visible { store.closing = false } }
                sender.reply(toApplicationShouldTerminate: ready)
                return
            }
            if updates?.restartRequested == true {
                updates?.cancelRestart()
                for store in visible { store.closing = false }
                await showRillNotice(
                    "Restart canceled",
                    message:
                        "Couldn’t save all workspaces. Retry saving before installing. Your update is still staged."
                )
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            let quit = await confirmRillActionAsync(
                "Quit with unsaved changes?",
                message:
                    "Cancel to export your edits or retry saving. Quitting now will discard changes that are still in memory.",
                action: "Quit Without Saving", destructive: true)
            if quit {
                for store in stores { await store.stopLocalListeners() }
            } else {
                for store in visible { store.closing = false }
            }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }
}
