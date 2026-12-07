import CoreEngine
import SwiftUI

struct PanelContentView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var focus

    private var swap: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6))
    }

    private var phase: PanelPhase { state.shownPhase }

    private var showsDropState: Bool {
        phase == .dropZone || (state.items.isEmpty && phase != .choosingGoal)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Group {
                if phase == .choosingGoal {
                    GoalChoiceView()
                        .transition(swap)
                } else if phase == .mergeSetup {
                    MergeSetupView()
                        .transition(swap)
                } else if showsDropState {
                    DropStateView(focus: focus)
                        .transition(swap)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        if phase == .addingMore {
                            AddMoreView()
                        }
                        ResultsView(focus: focus, compact: false)
                    }
                    .transition(swap)
                }
            }
            if let notice = state.notice {
                Label {
                    Text(notice)
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
                .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.compress.vertical")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.tint)
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                switch phase {
                case .choosingGoal: state.cancelGoalChoice()
                case .mergeSetup: state.cancelMerge()
                default: state.hidePanel()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(.fill.tertiary, in: .circle)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(state.isProcessing ? nil : .cancelAction)
            .accessibilityLabel("Close")
            .help("Close")
        }
    }

    private var title: LocalizedStringResource {
        if phase == .choosingGoal { return "Choose a goal" }
        if phase == .addingMore { return "Add more" }
        if phase == .mergeSetup { return "Combine into one PDF" }
        if showsDropState { return "Drop here" }
        return state.isProcessing ? "Shrinking…" : "All done"
    }
}

struct DropStateView: View {
    let focus: Namespace.ID
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 8) {
            GoalTile(goal: .auto, style: .hero)
            VStack(spacing: 8) {
                GoalTile(goal: .customSize, style: .wide)
                TargetSizePicker()
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
            }
            .padding(6)
            .background(.fill.quinary, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator, lineWidth: 1)
            }
            GoalTile(goal: .smallest, style: .wide)
            Button {
                state.chooseFilesThenGoal()
            } label: {
                Label("Choose files…", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .help("Choose images or PDFs, then pick a goal")
            Text("⌘V pastes an image from the clipboard")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}

struct TargetSizePicker: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let settings = state.settings
        let options = TargetSizeChoice.orderedOptions(customMB: settings.customTargetMB)
        let selection = Binding<TargetSizeChoice>(
            get: { TargetSizeChoice.displayedSelection(settings.targetChoice, customMB: settings.customTargetMB) },
            set: { settings.targetChoice = $0 }
        )
        VStack(alignment: .leading, spacing: 4) {
            Picker("Size limit", selection: selection) {
                ForEach(options) { option in
                    Text(verbatim: option.isCustom ? "\(Formatting.bytes(option.bytes)) ✎" : Formatting.bytes(option.bytes))
                        .tag(option.choice)
                        .accessibilityLabel(
                            option.isCustom
                                ? Text("\(Formatting.bytes(option.bytes)), custom size") : Text(verbatim: Formatting.bytes(option.bytes)))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            if options.contains(where: \.isCustom) {
                Text("✎ custom size – change it in Settings")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Size limit for “Fit to size”")
        .help("Set your own size in Settings under “Saving”.")
    }
}

struct GoalChoiceView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(state.pendingURLs.count) files ready")
                .font(.callout)
                .foregroundStyle(.secondary)
            let onlySVG = !state.pendingURLs.isEmpty && state.pendingURLs.allSatisfy { $0.pathExtension.lowercased() == "svg" }
            ForEach(Goal.offered) { goal in
                Button {
                    state.choose(goal)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: goal.symbolName)
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(goal.title).font(.body.weight(.medium))
                            Text(
                                goal == .customSize ? Goal.fitToSizeSubtitle(targetBytes: state.settings.targetBytes) : goal.subtitle
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .cardBackground()
                    .contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(onlySVG && goal != .auto)
                .opacity(onlySVG && goal != .auto ? 0.45 : 1)
            }
            if onlySVG {
                Text("For SVG there is only “Automatic”: the graphic is cleaned up and stays perfectly sharp.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if state.pendingURLs.count > 0 {
                TargetSizePicker()
            }
            Button("Cancel") { state.cancelGoalChoice() }
                .buttonStyle(.borderless)
                .controlSize(.small)
        }
    }
}

struct AddMoreView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let first = state.lastGoal
        let others = Goal.offered.filter { $0 != first }
        VStack(spacing: Design.Spacing.small) {
            GoalTile(goal: first, style: .wide)
            HStack(spacing: Design.Spacing.small) {
                ForEach(others) { goal in
                    GoalTile(goal: goal, style: .compact)
                }
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
