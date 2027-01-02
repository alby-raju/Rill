import AppKit
import RillCore
import SwiftUI

struct WorkbenchDetail: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var selector: WorkbenchSelector?
    @Binding var requestTransfer: RequestTransfer?
    let inlineRequestTabs: Bool
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool {
        #if DEBUG
            if RillPreview.accessibleSelector { return true }
        #endif
        return systemReduceMotion
    }
    @FocusState private var layoutFocused: Bool
    @ViewState private var restoringPointerFocus = false
    @AppStorage("requestLayout") private var requestLayout = "automatic"
    var body: some View {
        VStack(spacing: 0) {
            if store.selection != nil || !store.editor.openTabs.isEmpty {
                VStack(spacing: 0) {
                    if store.selection != nil { topbar(inlineRequestTabs: inlineRequestTabs) }
                    if !inlineRequestTabs && !store.editor.openTabs.isEmpty {
                        requestTabs.padding(.trailing, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background { RillPalette.chrome.ignoresSafeArea(edges: .top) }
                .onDisappear { selector = nil }
                Divider()
            }
            if let request = store.selected {
                RequestEditor(request: store.binding(for: request))
            } else if let selection = store.selection, store.editor.spaceTabID == selection {
                WorkspaceOverview()
            } else if let collection = store.editor.collectionTab(
                store.selection, in: store.workspace)
            {
                CollectionOverview(collection: collection).id(collection.id)
            } else {
                WelcomeView()
            }
            Divider()
            HStack(spacing: 8) {
                if store.failedSave != nil, store.persistenceAvailable {
                    Button("Save failed", systemImage: "exclamationmark.triangle") {
                        store.showSaveFailure = true
                    }
                    .buttonStyle(RillInlineButtonStyle())
                    .foregroundStyle(RillPalette.destructive)
                    .rillControlProbe("save.review")
                } else {
                    if store.persistenceHealth == .saved && !store.checkpointFailed {
                        Image(systemName: "checkmark.circle").foregroundStyle(RillPalette.accent)
                    }
                    Text(store.saveStatus).lineLimit(1).layoutPriority(1)
                        .help(store.saveStatus)
                        .task(id: store.apiImportStatus) {
                            guard store.apiImportStatus != nil else { return }
                            do { try await Task.sleep(for: .seconds(8)) } catch { return }
                            store.apiImportStatus = nil
                        }
                }
                Spacer(minLength: 0)
                if store.failedSave == nil && store.persistenceAvailable {
                    ExplanationShortcut()
                    Spacer(minLength: 0)
                }
                Button("⌘K  Search") { store.showPalette = true }
                    .buttonStyle(RillInlineButtonStyle()).fixedSize()
                    .rillControlProbe("footer.search")
                    .help("Search requests, tools and help").rillExplain("Search Rill")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).padding(
                .vertical, 9
            )
            .background(RillPalette.chrome)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RillPalette.canvas)
            .overlay {
                ZStack {
                    if let selector {
                        ContainedWorkbenchSelector(dismiss: { self.selector = nil }) {
                            if selector == .layout {
                                RequestLayoutSelectionPanel(selection: $requestLayout) {
                                    self.selector = nil
                                }
                            } else {
                                EnvironmentSelectionPanel { self.selector = nil }
                            }
                        }
                        .transition(
                            reduceMotion
                                ? .identity
                                : .opacity.combined(
                                    with: .scale(scale: 0.96, anchor: .topTrailing)))
                    }
                }
                .animation(
                    selector == nil
                        ? RillMotion.transition(reduceMotion) : RillMotion.panel(reduceMotion),
                    value: selector)
            }
    }

    private var requestTabs: some View {
        WorkbenchTabs(requestTransfer: $requestTransfer)
    }
    private func topbar(inlineRequestTabs: Bool) -> some View {
        HStack(spacing: RillSpacing.controls) {
            if inlineRequestTabs {
                requestTabs
                Button {
                    store.openSpaceTab()
                } label: {
                    Image(systemName: "square.split.2x2")
                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .help("Open workspace tab").accessibilityLabel("Open workspace tab")
            } else {
                Button {
                    store.openSpaceTab()
                } label: {
                    Label("Workbench", systemImage: "square.split.2x2").font(
                        .callout.weight(.medium))
                }.buttonStyle(RillButtonStyle(emphasis: .quiet)).help(
                    "Open workspace tab"
                )
                .accessibilityLabel("Open workspace tab")
            }
            Spacer()
            AskRillButton(chatVisible: store.agentChatVisible) { store.openAgentHome() }
            Divider().frame(height: 20)
            EnvironmentSwitcher { selector = selector == .environment ? nil : .environment }
                .environment(\.rillExpanded, selector == .environment)
            RequestLayoutSelector { selector = selector == .layout ? nil : .layout }
                .environment(\.rillExpanded, selector == .layout)
                .focusable()
                .focused($layoutFocused)
                .focusEffectDisabled(restoringPointerFocus)
                .onChange(of: layoutFocused) { _, focused in
                    if !focused { restoringPointerFocus = false }
                }
                .onChange(of: selector) { previous, current in
                    // When the focused row disappears, AppKit can otherwise select the
                    // first editable field in the newly arranged workbench (the title).
                    if previous == .layout && current == nil {
                        let event = NSApp.currentEvent?.type
                        restoringPointerFocus = event != .keyDown && event != .keyUp
                        layoutFocused = true
                    }
                }
                .rillControlProbe("layout.button")
            Button {
                store.showPalette = true
            } label: {
                Image(systemName: "command")
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon)).help("Search Rill (⌘K)")
                .accessibilityLabel("Search Rill").rillControlProbe("toolbar.search")
        }.padding(.leading, inlineRequestTabs ? 0 : 20).padding(.trailing, 20)
            .padding(.vertical, inlineRequestTabs ? 12 : 9)
    }
}

// Measuring the tab strip should invalidate only this row.
private struct WorkbenchTabs: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var requestTransfer: RequestTransfer?
    @ViewState private var tabStripWidth: CGFloat?
    var body: some View {
        let options: [(RequestTabFilter, String)] =
            [(.all, "All collections"), (.unfiled, "Unfiled")]
            + store.workspace.collections.map { (.collection($0.id), $0.name) }
        return HStack(spacing: RillSpacing.controls) {
            tabbar.frame(maxWidth: tabStripWidth)
            if store.selected != nil || store.tabFilter != .all {
                RequestChoice(
                    title: "Filter open tabs",
                    value: options.first { $0.0 == store.tabFilter }?.1 ?? "All collections",
                    selection: Binding(get: { store.tabFilter }, set: { store.filterTabs($0) }),
                    options: options
                ).frame(width: 148).disabled(store.running)
            }
            if let request = store.selected {
                Button {
                    store.testInChat(request.id)
                } label: {
                    Image(systemName: "flask.fill").foregroundStyle(RillPalette.accent)
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .help("Test with AI").accessibilityLabel("Test with AI")
                .rillControlProbe("chat.test")
            }
        }
    }

    private func tabLabel(_ id: UUID) -> some View {
        HStack(spacing: 6) {
            if store.editor.pinnedTabs.contains(id) {
                Image(systemName: "pin.fill")
            }
            if let request = store.request(id) {
                Text(request.method.rawValue)
                    .font(
                        .system(
                            size: 10, weight: .bold, design: .monospaced)
                    )
                    .foregroundStyle(methodColor(request.method))
                if store.selection == id {
                    // The active tab doubles as the title field. Bound long names
                    // so editing can never push the adjacent actions offscreen.
                    Text(request.name.isEmpty ? "Request name" : request.name)
                        .lineLimit(1).frame(minWidth: 88, maxWidth: 194)
                        .hidden().overlay {
                            TextField("Request name", text: store.binding(for: request).name)
                                .textFieldStyle(.plain).lineLimit(1)
                                .accessibilityLabel("Request name")
                                .help("Rename this request")
                                .rillControlProbe("request.name")
                        }
                } else {
                    Text(request.name).lineLimit(1).frame(maxWidth: 200)
                }
                if let status = store.lastStatus(id) {
                    Text(String(status)).monospacedDigit()
                        .foregroundStyle(
                            status < 400 ? RillPalette.accent : .orange
                        )
                        .accessibilityLabel("Last HTTP status \(status)")
                }
            } else if id == store.editor.spaceTabID {
                Label(
                    store.workspace.name ?? "Workspace",
                    systemImage: "square.grid.2x2"
                )
                .lineLimit(1).frame(maxWidth: 200)
            } else if let group = store.editor.collectionTab(
                id, in: store.workspace)
            {
                Label(
                    group.name, systemImage: group.icon?.symbol ?? "folder"
                )
                .lineLimit(1).frame(maxWidth: 200)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, store.editor.pinnedTabs.contains(id) ? 12 : 8)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }

    private func closeTabLabel(_ id: UUID) -> String {
        if id == store.editor.spaceTabID { return "Close workspace tab" }
        if let group = store.editor.collectionTab(id, in: store.workspace) {
            return "Close collection tab \(group.name)"
        }
        let name = store.request(id)?.name ?? ""
        return name.isEmpty ? "Close untitled request tab" : "Close request tab \(name)"
    }

    private var tabbar: some View {
        let tabs = store.visibleTabs
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(tabs, id: \.self) { id in
                        HStack(spacing: 0) {
                            if store.selection == id && store.selected != nil {
                                tabLabel(id)
                            } else {
                                Button {
                                    store.selection = id
                                } label: {
                                    tabLabel(id)
                                }.buttonStyle(RillInlineButtonStyle(showsGlass: false))
                            }
                            if !store.editor.pinnedTabs.contains(id) {
                                Button {
                                    store.closeTab(id)
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 9))
                                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                                    .help("Close tab")
                                    .accessibilityLabel(closeTabLabel(id))
                            }
                        }.font(.callout.weight(.medium))
                            .padding(.trailing, store.editor.pinnedTabs.contains(id) ? 0 : 4)
                            .rillSelection(store.selection == id)
                            .overlay(
                                RequestTabMenu(
                                    request: store.request(id) != nil,
                                    pinned: store.editor.pinnedTabs.contains(id),
                                    canEdit: store.canEdit,
                                    hasLeft: tabs.first != id,
                                    hasRight: tabs.last != id
                                ) { action in
                                    guard store.editor.openTabs.contains(id) else { return }
                                    switch action {
                                    case .pin: store.togglePin(id)
                                    case .close: store.closeTab(id, force: true)
                                    case .left: store.closeTabs(.left, relativeTo: id)
                                    case .right: store.closeTabs(.right, relativeTo: id)
                                    case .all: store.closeTabs(.all)
                                    case .askRill: store.testInChat(id)
                                    case .duplicate: store.duplicateRequests([id])
                                    case .move:
                                        requestTransfer = RequestTransfer(
                                            requestIDs: [id], copy: false)
                                    }
                                }
                            ).id(id).accessibilityAddTraits(
                                store.selection == id ? .isSelected : [])
                    }
                }.padding(.leading, 16).padding(.trailing, store.selected == nil ? 16 : 2)
                    .modifier(GlassSelectionGroup(selection: store.selection, radius: 18))
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        tabStripWidth = $0
                    }
            }.onChange(of: store.tabFilter) {
                if let id = store.selection { proxy.scrollTo(id, anchor: nil) }
            }.onChange(of: store.selection, initial: true) { _, id in
                if let id { proxy.scrollTo(id, anchor: nil) }
            }
        }
        // A horizontal lazy stack otherwise competes with the editor for vertical
        // space. Reserve the same height for requests and collections.
        .frame(height: RillControlSize.compact.height + 14)
    }
}

extension WorkbenchStore {
    func binding(for request: RequestDraft) -> Binding<RequestDraft> {
        Binding(get: { self.request(request.id) ?? request }, set: { self.update($0) })
    }
}
