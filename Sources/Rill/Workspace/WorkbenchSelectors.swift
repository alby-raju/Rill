import AppKit
import RillCore
import SwiftUI

struct SelectionRow: View {
    let title: String
    var detail = ""
    var icon = "folder"
    var selected = false
    var focusOnAppear = false
    var tint = RillPalette.accent
    var action: () -> Void
    @FocusState private var focused: Bool
    @ViewState private var hovered = false
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    // These rows keep their editor alongside the list. After selection, hand
    // focus to that item's existing name field. Pickers have no rename action.
    func renamable(_ id: UUID, focus: FocusState<UUID?>.Binding) -> some View {
        func rename() {
            action()
            Task { @MainActor in
                await Task.yield()
                focus.wrappedValue = id
            }
        }
        return
            self
            .simultaneousGesture(TapGesture(count: 2).onEnded { rename() })
            .accessibilityAction(named: "Rename") { rename() }
            .help(title + " · Double-click to rename")
            .rillControlProbe("editable.row." + id.uuidString)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(tint).frame(width: 30, height: 30)
                    .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                    if !detail.isEmpty {
                        Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(RillPalette.accent)
                }
            }.padding(.horizontal, 8).padding(.vertical, 7)
                .frame(
                    maxWidth: .infinity, minHeight: RillControlSize.row.height, alignment: .leading
                )
                .background(
                    selected
                        ? RillPalette.accent.opacity(0.12)
                        : hovered ? Color.primary.opacity(0.05) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .contentShape(Rectangle())
        }.buttonStyle(RillInlineButtonStyle(showsGlass: false)).focusEffectDisabled().focused(
            $focused
        )
        .onAppear { if focusOnAppear { focused = true } }
        .overlay(
            RoundedRectangle(cornerRadius: 8).strokeBorder(
                focused ? RillPalette.accent : .clear, lineWidth: 1.5
            )
            .allowsHitTesting(false)
        )
        .animation(RillMotion.transition(reduceMotion), value: hovered)
        .onHover { hovered = $0 }.help(title).accessibilityAddTraits(
            selected ? [.isSelected] : [])
    }
}

enum WorkbenchSelector: String {
    case environment, layout
}

struct EnvironmentSwitcher: View {
    @EnvironmentObject var store: WorkbenchStore
    var action: () -> Void
    var body: some View {
        let name = store.environment?.name ?? "No environment"
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up")
                Text(name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                RillChevron().font(.caption.bold()).foregroundStyle(.secondary)
            }
        }.buttonStyle(RillButtonStyle()).accessibilityLabel("Choose environment")
            .frame(width: RillControlWidth.search).accessibilityValue(name).help(name)
    }
}

struct EnvironmentSelectionPanel: View {
    @EnvironmentObject var store: WorkbenchStore
    var dismiss: () -> Void
    @ViewState private var search = ""
    @FocusState private var searchFocused: Bool
    private var matches: [RillCore.Environment] {
        store.workspace.environments.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Environment").font(.headline).padding(.trailing, 34)
            if store.workspace.environments.count > 5 {
                RillSearchField("Find environment", text: $search, focus: $searchFocused)
                    .onAppear { searchFocused = true }
                    .onSubmit {
                        guard !search.isEmpty, matches.count == 1, let match = matches.first
                        else { return }
                        choose(match.id)
                    }
                    .accessibilityHint("Press Return to select a single matching environment")
            }
            RillScrollView {
                LazyVStack(spacing: 3) {
                    SelectionRow(
                        title: "No environment",
                        detail: "Use request values without environment variables",
                        icon: "circle.slash",
                        selected: store.workspace.selectedEnvironmentID == nil,
                        focusOnAppear: store.workspace.selectedEnvironmentID == nil
                            && store.workspace.environments.count <= 5
                    ) { choose(nil) }
                    ForEach(matches) { environment in
                        SelectionRow(
                            title: environment.name,
                            detail: "\(environment.variables.count) local variables",
                            icon: "square.stack.3d.up",
                            selected: store.workspace.selectedEnvironmentID == environment.id,
                            focusOnAppear: store.workspace.selectedEnvironmentID == environment.id
                                && store.workspace.environments.count <= 5
                        ) { choose(environment.id) }
                    }
                    if matches.isEmpty && !search.isEmpty {
                        Text("No matching environments").font(.caption).foregroundStyle(.secondary)
                            .padding(10)
                    }
                }.padding(.trailing, matches.count > 4 ? 12 : 0)
            }.frame(
                height: min(
                    76 + (matches.isEmpty && !search.isEmpty ? 40 : CGFloat(matches.count) * 62),
                    270))
            Divider()
            Button("Manage Environments", systemImage: "slider.horizontal.3") {
                dismiss()
                store.showEnvironments = true
            }.buttonStyle(RillButtonStyle()).frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(16)
    }
    private func choose(_ id: UUID?) {
        store.workspace.selectedEnvironmentID = id
        store.persist()
        dismiss()
    }
}

struct RequestLayoutSelector: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "rectangle.split.2x1")
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon)).help(
            "Request and response layout"
        )
        .accessibilityLabel("Request and response layout")
    }
}

struct RequestLayoutSelectionPanel: View {
    @Binding var selection: String
    var dismiss: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Response layout").font(.headline).padding(10).padding(.trailing, 34)
            choice("automatic", "Automatic", "Adapts to your window width", "rectangle.3.group")
            choice(
                "horizontal", "Side by side", "Request on the left, response on the right",
                "rectangle.split.2x1")
            choice("vertical", "Stacked", "Request above the response", "rectangle.split.1x2")
        }.padding(8)
    }
    private func choice(_ value: String, _ title: String, _ detail: String, _ icon: String)
        -> some View
    {
        SelectionRow(
            title: title, detail: detail, icon: icon, selected: selection == value,
            focusOnAppear: selection == value
        ) {
            selection = value
            dismiss()
        }
        #if DEBUG
            .background(SelectorBoundsProbe(identifier: "rill.selector.choice." + value))
        #endif
    }
}

/// Unlike a floating NSPopover, this surface is always bounded by the workbench window.
struct ContainedWorkbenchSelector<Content: View>: View {
    var dismiss: () -> Void
    @ViewBuilder var content: () -> Content
    @ViewState private var contentHeight: CGFloat = 300
    var body: some View {
        GeometryReader { viewport in
            // The top bar uses a standard control with nine points above and below.
            let top = RillControlSize.icon.height + 18 + 6
            let inset: CGFloat = 20
            let width = min(354, max(0, viewport.size.width - 2 * inset))
            let height = min(contentHeight, max(0, viewport.size.height - top - inset))
            ZStack(alignment: .topTrailing) {
                SelectorDismissBackdrop(
                    panel: CGRect(
                        x: viewport.size.width - width - inset, y: top,
                        width: width, height: height
                    ), dismiss: dismiss
                ).accessibilityHidden(true)
                ScrollView {
                    content()
                        .background {
                            GeometryReader { contentBounds in
                                Color.clear.preference(
                                    key: SelectorHeightKey.self, value: contentBounds.size.height)
                            }
                        }
                }
                .frame(width: width, height: height)
                .onPreferenceChange(SelectorHeightKey.self) { contentHeight = $0 }
                .background(RillPalette.dialog, in: RoundedRectangle(cornerRadius: 15))
                .overlay { RillOutline(shape: RoundedRectangle(cornerRadius: 15)) }
                .overlay(alignment: .topTrailing) {
                    RillDialogCloseButton(action: dismiss)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Close selector")
                        .padding(10)
                }
                .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
                #if DEBUG
                    .background(SelectorBoundsProbe())
                #endif
                .rillOverlayEscape(dismiss)
                .padding(.top, top).padding(.trailing, inset)
            }
        }
    }
}

#if DEBUG
    private struct SelectorBoundsProbe: NSViewRepresentable {
        var identifier = "rill.selector.bounds"
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            view.identifier = NSUserInterfaceItemIdentifier(identifier)
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }
#endif

private struct SelectorHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Own click-away events above native request/response hosts without intercepting panel controls.
private struct SelectorDismissBackdrop: NSViewRepresentable {
    var panel: CGRect
    var dismiss: () -> Void
    func makeNSView(context: Context) -> Backdrop { Backdrop() }
    func updateNSView(_ view: Backdrop, context: Context) {
        view.panel = panel
        view.dismiss = dismiss
    }
    final class Backdrop: NSView {
        var panel = CGRect.zero
        var dismiss: () -> Void = {}
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            if panel.contains(convert(point, from: superview)) { return nil }
            return super.hitTest(point)
        }
        override func mouseDown(with event: NSEvent) { dismiss() }
        // Consume the matching release instead of forwarding it to underlying editors.
        override func mouseUp(with event: NSEvent) {}
    }
}
