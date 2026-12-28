import Combine
import RillCore
import SwiftUI

// Explicit type alias avoids macro/type name ambiguity in newer SDKs.
typealias ViewState<Value> = SwiftUI.State<Value>

@main struct RillApp: App {
    @NSApplicationDelegateAdaptor(RillAppDelegate.self) private var delegate
    @SwiftUI.Environment(\.openWindow) private var openWindow
    @StateObject private var discovery = ReleaseDiscovery()
    @ViewState private var showAccount = false
    @ViewState private var showSuggestion = false
    @StateObject private var spaces = LocalSpaces()
    private var store: WorkbenchStore { spaces.store }
    @AppStorage("appearance", store: RillPreview.preferences) private var appearance = "system"
    @StateObject private var colors = RillAppearance()
    var body: some Scene {
        WindowGroup {
            WorkbenchView().environmentObject(store).environmentObject(spaces)
                .id(ObjectIdentifier(store)).defaultAppStorage(RillPreview.preferences)
                .disabled(store.settingsSection != nil)
                .accessibilityHidden(store.settingsSection != nil)
                .overlay {
                    if store.settingsSection != nil {
                        RillSettingsView(appearance: $appearance)
                            .environmentObject(store)
                    }
                }
                .rillWindowChrome(
                    expanded: store.agentChatExpanded, settings: store.settingsSection != nil
                )
                .onAppear {
                    delegate.store = store
                    delegate.updates = discovery
                    if let url = RillResources.url(forResource: "Rill", withExtension: "icns") {
                        NSApplication.shared.applicationIconImage = NSImage(contentsOf: url)
                    }
                }
                .onChange(of: ObjectIdentifier(store)) { _, _ in
                    delegate.store = store
                    showSuggestion = false
                    showAccount = false
                }
                .task(id: ObjectIdentifier(store)) {
                    if store.allowsLocalSpaces { await store.accountSync.monitor(store) }
                }
                .onReceive(store.accountSync.$requiresUpdate) { discovery.syncRequired = $0 }
                .sheet(isPresented: $showAccount) {
                    AccountSyncView(controller: store.accountSync).environmentObject(store)
                }
                .sheet(isPresented: $showSuggestion) {
                    RequestSuggestionView().environmentObject(store)
                }
                .sheet(isPresented: $discovery.panel) {
                    RillUpdateView(discovery: discovery)
                }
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
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 920)
        .onChange(of: appearance, initial: true) { _, value in colors.apply(value) }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { store.settingsSection = .general }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(store.loading || store.closing)
            }
            CommandGroup(replacing: .appInfo) {
                Button("About Rill") { openWindow(id: "about-rill") }
                Button("Copy Rill version · " + RillUpdates.currentTag) {
                    MessageClipboard.copy(RillUpdates.currentTag + " (" + RillVersion.build + ")")
                }
                Button(
                    discovery.menuTitle
                ) {
                    discovery.panel = true
                    Task { await discovery.check() }
                }
            }
            CommandGroup(replacing: .newItem) {
                Group {
                    Button("New Request") { store.newRequest() }.keyboardShortcut("n")
                    Button("Draft from Description…") { showSuggestion = true }
                        .keyboardShortcut("i").disabled(!store.canEdit)
                    Button("Account Sync…") { showAccount = true }
                        .disabled(!store.allowsLocalSpaces || !store.canEdit)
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
            CommandGroup(replacing: .help) {
                Group {
                    Button("Rill Offline Help") { store.showHelp = true }.keyboardShortcut(
                        "?", modifiers: .command)
                    Button("Export Support Diagnostics…") { store.exportDiagnostics() }
                }.disabled(store.settingsSection != nil)
            }
            CommandGroup(replacing: .saveItem) {}
            CommandMenu("Request") {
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
                    Button("Find Request") { store.showPalette = true }.keyboardShortcut("k")
                    Divider()
                    Menu("Tabs") {
                        Button("New Request Tab") { store.newRequest() }.keyboardShortcut("t")
                        Button("Open Workspace Tab") { store.openSpaceTab() }
                        Button("Previous Tab") { store.cycleTab(-1) }
                            .keyboardShortcut("[", modifiers: [.command, .shift]).disabled(
                                store.editor.openTabs.count < 2)
                        Button("Next Tab") { store.cycleTab(1) }
                            .keyboardShortcut("]", modifiers: [.command, .shift]).disabled(
                                store.editor.openTabs.count < 2)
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
            CommandMenu("Workspace") {
                Group {
                    Button("Browse Tools…") { store.showToolBrowser = true }.disabled(
                        !store.canEdit)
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
    weak var store: WorkbenchStore?
    weak var updates: ReleaseDiscovery?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        guard !store.importing else {
            store.error = "Wait for the workspace operation to finish before quitting."
            return .terminateCancel
        }
        store.cancelOAuth()
        store.closing = true
        store.cancel()
        Task {
            let saved = await store.flushPendingChanges()
            if saved {
                await updates?.finishAtCleanQuit()
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            let alert = NSAlert()
            alert.messageText = "Some changes have not been saved"
            alert.informativeText =
                "Cancel quitting to export your edits or retry saving. Quitting without saving loses in-memory changes."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
            let quit = alert.runModal() == .alertSecondButtonReturn
            if !quit { store.closing = false }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }
}
