import SwiftUI

enum RillDialogLayout {
    static let width: CGFloat = 560
    static let minimumHeight: CGFloat = 210
    static let inset: CGFloat = 32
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
