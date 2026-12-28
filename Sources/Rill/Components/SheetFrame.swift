import SwiftUI

/// Compact decisions share a baseline size. Larger forms and reviews scale at 7:5.
struct RillDialogLayout {
    static let decision = Self(width: 322, height: 216, inset: 22)
    static let prompt = Self(width: 448)
    static let form = Self(width: 560)
    static let review = Self(width: 756)
    let width: CGFloat
    let height: CGFloat
    let inset: CGFloat

    private init(width: CGFloat, height: CGFloat? = nil, inset: CGFloat = 28) {
        self.width = width
        self.height = height ?? width * 5 / 7
        self.inset = inset
    }
}

/// Match SwiftUI sheets when a menu command or import needs an AppKit panel.
@MainActor private func dialogPanel<Content: View>(
    owner: NSWindow?, @ViewBuilder content: (NSPanel) -> Content
) -> NSPanel {
    let panel = NSPanel(
        contentRect: .zero, styleMask: [.titled, .fullSizeContentView],
        backing: .buffered, defer: true)
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.appearance = owner?.appearance
    let host = NSHostingView(rootView: content(panel))
    host.safeAreaRegions = []
    let size = host.fittingSize
    panel.contentView = host
    // The full-size content view already includes the hidden title bar. Setting
    // the content size adds the title bar again for a standalone modal panel.
    panel.setFrame(NSRect(origin: .zero, size: size), display: false)
    return panel
}

@MainActor func runRillDialog<Content: View>(
    @ViewBuilder content: (_ finish: @escaping (NSApplication.ModalResponse) -> Void) -> Content
) -> NSApplication.ModalResponse {
    let owner = NSApp.keyWindow ?? NSApp.mainWindow
    let panel = dialogPanel(owner: owner) { window in
        content { [weak window] result in
            guard let window, window === NSApp.modalWindow else { return }
            NSApp.stopModal(withCode: result)
        }
    }
    panel.isMovableByWindowBackground = true
    if let owner {
        let size = panel.frame.size
        let origin = NSPoint(
            x: owner.frame.midX - size.width / 2, y: owner.frame.midY - size.height / 2)
        let frame = panel.constrainFrameRect(NSRect(origin: origin, size: size), to: owner.screen)
        panel.setFrame(frame, display: false)
    } else {
        panel.center()
    }
    defer { panel.orderOut(nil) }
    return NSApp.runModal(for: panel)
}

@MainActor func presentImportSheet<Content: View>(
    in window: NSWindow, @ViewBuilder content: (_ finish: @escaping (Bool) -> Void) -> Content
) async -> Bool {
    guard window.isVisible else { return false }
    let sheet = dialogPanel(owner: window) { sheet in
        content { [weak sheet] accepted in
            guard let sheet else { return }
            sheet.sheetParent?.endSheet(sheet, returnCode: accepted ? .OK : .cancel)
        }
    }
    return await window.beginSheet(sheet) == .OK
}

/// A quiet tint near the heading, with a neutral canvas for the working area.
struct RillToolBackdrop: View {
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RillPalette.canvas.overlay(alignment: .top) {
            if !opaque && contrast != .increased {
                LinearGradient(
                    colors: [RillPalette.info, RillPalette.accent, RillPalette.info],
                    startPoint: .topLeading, endPoint: .trailing
                )
                .opacity(0.09)
                .mask(
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                )
                .frame(maxHeight: 210)
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

extension View {
    /// Compact dialogs grow with their text. Only scrolling editors need a set height.
    func rillDialogFrame(_ layout: RillDialogLayout = .prompt, scrolling: Bool = false) -> some View
    {
        padding(layout.inset)
            .frame(width: layout.width, height: scrolling ? layout.height : nil)
            .frame(minHeight: layout.height)
            .environment(\.rillFooterSpacing, 20)
            .rillToolControls()
    }

    /// Let the sheet fit a shorter display while keeping the intended size on a large one.
    /// Tool forms and results scroll independently inside this frame.
    func rillSheetFrame(width: CGFloat, height: CGFloat) -> some View {
        frame(
            minWidth: min(width, 980), idealWidth: width, maxWidth: width,
            minHeight: min(height, 600), idealHeight: height, maxHeight: height
        )
        .presentationSizing(.fitted)
    }
}
