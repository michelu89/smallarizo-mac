import DropKit
import SwiftUI

extension PanelPosition {
    var title: LocalizedStringResource {
        switch self {
        case .topLeft: "Top left"
        case .top: "Top"
        case .topRight: "Top right"
        case .left: "Left"
        case .right: "Right"
        case .bottomLeft: "Bottom left"
        case .bottom: "Bottom"
        case .bottomRight: "Bottom right"
        }
    }

    static let grid: [[PanelPosition?]] = [
        [.topLeft, .top, .topRight],
        [.left, nil, .right],
        [.bottomLeft, .bottom, .bottomRight],
    ]
}

struct PanelPositionPicker: View {
    @Binding var selection: PanelPosition
    var cell: CGFloat = 22

    var body: some View {
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        if let position = PanelPosition.grid[row][column] {
                            button(for: position)
                        } else {
                            Image(systemName: "display")
                                .font(.system(size: cell * 0.5))
                                .foregroundStyle(.tertiary)
                                .frame(width: cell * 1.4, height: cell)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .padding(4)
        .background(.fill.quaternary, in: .rect(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Where it appears")
    }

    private func button(for position: PanelPosition) -> some View {
        let isSelected = position == selection
        return Button {
            withAnimation(Design.Motion.standard) { selection = position }
        } label: {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary))
                .frame(width: cell * 1.4, height: cell)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(Text(position.title))
        .accessibilityLabel(Text(position.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
