import SwiftUI

enum RillDialogLayout {
    static let width: CGFloat = 560
    static let minimumHeight: CGFloat = 210
    static let inset: CGFloat = 32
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
    func rillDialogFrame(height: CGFloat? = nil) -> some View {
        padding(RillDialogLayout.inset)
            .frame(width: RillDialogLayout.width, height: height)
            .frame(minHeight: RillDialogLayout.minimumHeight)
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
