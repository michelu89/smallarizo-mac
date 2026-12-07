import CoreEngine
import DropKit
import SwiftUI

struct PanelRootView: View {
    let sizeSink: SizeSink
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width = Design.panelWidth
    static let cornerRadius = Design.Radius.panel
    static let screenGap: CGFloat = 12
    static let shadowRoom: CGFloat = 16
    static let verticalSlide: CGFloat = 900

    private var position: PanelPosition { state.settings.panelPosition }

    var body: some View {
        PanelContentView()
            .padding(12)
            .frame(width: Self.width)
            .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
            .padding(Self.insets(for: position))
            .fixedSize()
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: { size in
                sizeSink.handler?(size)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: position))
            .offset(hiddenOffset)
            .opacity(!reduceMotion || state.isPanelPresented ? 1 : 0)
    }

    private var hiddenOffset: CGSize {
        guard !reduceMotion, !state.isPanelPresented else { return .zero }
        switch position.slideEdge {
        case .maxX: return CGSize(width: Self.width + 40, height: 0)
        case .minX: return CGSize(width: -(Self.width + 40), height: 0)
        case .maxY: return CGSize(width: 0, height: -Self.verticalSlide)
        default: return CGSize(width: 0, height: Self.verticalSlide)
        }
    }

    static func insets(for position: PanelPosition) -> EdgeInsets {
        let edge = position.slideEdge
        return EdgeInsets(
            top: edge == .maxY ? screenGap : shadowRoom,
            leading: edge == .minX ? screenGap : shadowRoom,
            bottom: edge == .minY ? screenGap : shadowRoom,
            trailing: edge == .maxX ? screenGap : shadowRoom
        )
    }

    static func alignment(for position: PanelPosition) -> Alignment {
        switch position {
        case .topLeft: .topLeading
        case .left: .leading
        case .top: .top
        case .topRight: .topTrailing
        case .right: .trailing
        case .bottomLeft: .bottomLeading
        case .bottom: .bottom
        case .bottomRight: .bottomTrailing
        }
    }
}
