import SwiftUI

extension View {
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
