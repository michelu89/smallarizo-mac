import CoreEngine
import DropKit
import SwiftUI

struct GoalTile: View {
    enum Style { case hero, compact, wide }

    let goal: Goal
    let style: Style
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let previewTargeted: Bool

    init(goal: Goal, style: Style, previewTargeted: Bool = false) {
        self.goal = goal
        self.style = style
        self.previewTargeted = previewTargeted
    }

    private var isTargeted: Bool { previewTargeted || state.hoveredGoal == goal }
    private var isDimmed: Bool { state.hoveredGoal != nil && !isTargeted }
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var isPressed = false

    var body: some View {
        Button {
            state.chooseFiles(for: goal)
        } label: {
            label
                .frame(maxWidth: .infinity)
                .background(background)
                .contentShape(.rect(cornerRadius: cornerRadius))
        }
        .buttonStyle(.plain)
        .overlay {
            if !isSnapshot {
                DropTargetArea(
                    onHoverChange: { targeted in state.dropHoverChanged(goal, entered: targeted) },
                    onPressChange: { isPressed = $0 },
                    onDrop: { urls in state.receiveDrop(urls, goal: goal) },
                    onDropAccepted: { state.dropAccepted() },
                    inboxFolder: { AppState.newInboxFolder() },
                    onClick: { state.chooseFiles(for: goal) }
                )
                .accessibilityHidden(true)
            }
        }
        .scaleEffect(scale)
        .opacity(isDimmed ? 0.55 : 1)
        .accessibilityLabel(Text(goal.title))
        .accessibilityValue(Text(subtitle))
        .accessibilityHint("Drop images here or click to choose images.")
    }

    private var subtitle: LocalizedStringResource {
        goal == .customSize ? Goal.fitToSizeSubtitle(targetBytes: state.settings.targetBytes) : goal.subtitle
    }

    private var scale: CGFloat {
        guard !reduceMotion else { return 1 }
        if isTargeted { return style == .hero ? 1.02 : 1.03 }
        return isPressed ? 0.98 : 1
    }

    private var cornerRadius: CGFloat { style == .hero ? Design.Radius.hero : Design.Radius.card }

    @ViewBuilder
    private var label: some View {
        switch style {
        case .hero:
            VStack(spacing: 10) {
                Image(systemName: isTargeted ? "arrow.down.circle.fill" : goal.symbolName)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.tint)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 60, height: 60)
                    .background(.tint.opacity(isTargeted ? 0.22 : 0.12), in: .circle)
                VStack(spacing: 2) {
                    Text(goal.title)
                        .font(.title3.weight(.semibold))
                    Text(isTargeted ? "Release to shrink" : (state.dragConversionHint ?? subtitle))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 176)
        case .compact:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: goal.symbolName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(goal.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .frame(height: 96)
        case .wide:
            HStack(spacing: 10) {
                Image(systemName: goal.symbolName)
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(goal.title)
                        .font(.callout.weight(.medium))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
        }
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(isTargeted ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.fill.quaternary))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                        style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: style == .hero && !isTargeted ? [6, 5] : [])
                    )
            }
            .shadow(color: .black.opacity(isTargeted ? 0.12 : 0), radius: 12, y: 4)
    }
}
