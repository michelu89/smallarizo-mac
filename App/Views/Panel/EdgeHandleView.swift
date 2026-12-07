import DropKit
import SwiftUI

struct EdgeHandleView: View {
    @Environment(AppState.self) private var state
    @State private var isHovering = false

    private var isVertical: Bool { state.settings.panelPosition.handleIsVertical }

    var body: some View {
        let thickness: CGFloat = isHovering ? 6 : 4
        let length = PanelPlacement.handleLength - (isHovering ? 8 : 16)
        Capsule(style: .continuous)
            .fill(state.rejectsDrag ? AnyShapeStyle(.gray.opacity(0.5)) : AnyShapeStyle(.tint.opacity(isHovering ? 0.9 : 0.55)))
            .scaleEffect(state.rejectsDrag ? 0.8 : 1)
            .animation(Design.Motion.quick, value: state.rejectsDrag)
            .frame(width: isVertical ? thickness : length, height: isVertical ? length : thickness)
            .glassEffect(.regular, in: .capsule)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onHover { hovering in
                withAnimation(Design.Motion.quick) { isHovering = hovering }
            }
            .help("Smallarizo: drag images or PDFs here · Click: open or close")
            .accessibilityLabel("Smallarizo – open or close the drop area")
            .accessibilityAddTraits(.isButton)
    }
}
