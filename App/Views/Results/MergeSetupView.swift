import CoreEngine
import PDFEngine
import SwiftUI

struct MergeSetupView: View {
    @Environment(AppState.self) private var state

    private static let rowHeight: CGFloat = 46

    var body: some View {
        @Bindable var state = state
        let items = state.mergeItems
        VStack(alignment: .leading, spacing: 10) {
            Text("Page order – drag or use the arrows to change it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    MergeRow(item: item, position: index + 1, count: items.count)
                        .listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 3, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .onMove { state.moveMergeItems(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(items.count <= 6)
            .frame(height: min(CGFloat(items.count), 6) * Self.rowHeight)

            VStack(alignment: .leading, spacing: 6) {
                Picker("Size", selection: $state.mergeFitsSize) {
                    Text("Automatic").tag(false)
                    Text("Fit to size").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if state.mergeFitsSize {
                    TargetSizePicker()
                        .transition(.opacity)
                }
            }
            .animation(Design.Motion.standard, value: state.mergeFitsSize)

            notes

            HStack {
                Button("Cancel") { state.cancelMerge() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    state.createMergedPDF()
                } label: {
                    HStack(spacing: 6) {
                        if state.isMerging { ProgressView().controlSize(.small) }
                        Text("Create PDF")
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(state.isMerging || items.count < 2)
            }
            .controlSize(.large)
        }
    }

    @ViewBuilder
    private var notes: some View {
        let warnings = state.mergeWarnings
        VStack(alignment: .leading, spacing: 4) {
            Text("The originals are combined and then compressed once.")
            if warnings.signed > 0 {
                Label("Signed PDFs: the digital signature is no longer valid in the new PDF.", systemImage: "pencil.and.scribble")
                    .foregroundStyle(.orange)
            }
            if warnings.encrypted > 0 {
                Label("Password-protected PDFs: the new PDF has no password.", systemImage: "lock.open")
            }
            if warnings.animated > 0 {
                Label("Animated images: only the first frame goes into the PDF.", systemImage: "photo.artframe")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MergeRow: View {
    let item: FileItem
    let position: Int
    let count: Int
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(position)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Thumbnail(image: item.thumbnail)
                .frame(width: 30, height: 30)
                .clipShape(.rect(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(kindText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                state.moveMergeItem(item.id, by: -1)
            } label: {
                Image(systemName: "arrow.up")
            }
            .disabled(position == 1)
            .accessibilityLabel("Move up")
            .help("Move up")
            Button {
                state.moveMergeItem(item.id, by: 1)
            } label: {
                Image(systemName: "arrow.down")
            }
            .disabled(position == count)
            .accessibilityLabel("Move down")
            .help("Move down")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .frame(height: 40)
        .cardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(position). \(item.name)"))
    }

    private var kindText: LocalizedStringResource {
        item.result?.sourceKind == .pdf ? "PDF – pages stay as they are" : "Image – becomes one page"
    }
}

extension PDFMerger.Note {
    var message: LocalizedStringResource {
        switch self {
        case .passwordRemoved: "Note: the new PDF has no password."
        case .signatureInvalidated: "Note: the digital signature is no longer valid."
        case .animatedFirstFrameOnly: "Note: only the first frame of animated images."
        case .bookmarksDropped: "Note: bookmarks of the original PDFs are not included."
        }
    }
}
