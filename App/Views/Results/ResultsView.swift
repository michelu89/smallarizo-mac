import CoreEngine
import DropKit
import SwiftUI

struct ResultsView: View {
    let focus: Namespace.ID
    let compact: Bool
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.items.count > 1 {
                BatchSummary()
            }
            cards

            ForEach(state.items.filter(\.needsPassword)) { item in
                PasswordRow(item: item)
            }
            if let pdf = state.items.first(where: { $0.pages != nil && !$0.state.isTerminal }), let pages = pdf.pages {
                Text("Page \(pages.current) of \(pages.total)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            if state.skippedCount > 0 {
                Text("\(state.skippedCount) files skipped (format not supported): \(AppState.nameList(state.skippedNames))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if state.isProcessing {
                HStack {
                    Text("\(state.finishedCount) of \(state.items.count) done")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    Button("Cancel") { state.cancel() }
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                }
            } else if !state.results.isEmpty {
                if state.mailOffer && !compact {
                    MailOfferView()
                }
                if state.canMerge && !compact && !state.mailOffer {
                    Button {
                        state.requestMerge()
                    } label: {
                        Label("Combine into one PDF", systemImage: "square.stack")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .help("All files as one PDF – you choose order and size next.")
                }
                ActionRow(compact: compact)
            }
        }
    }
}

extension ResultsView {
    @ViewBuilder
    var cards: some View {
        let list = VStack(spacing: 8) {
            ForEach(state.items) { item in
                FileCard(item: item, showsDescription: state.items.count == 1)
                    .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .trailing).combined(with: .opacity)))
            }
        }
        if state.items.count <= (compact ? 2 : 5) {
            list
        } else {
            ScrollView { list }
                .frame(height: compact ? 150 : 380)
        }
    }
}

struct BatchSummary: View {
    @Environment(AppState.self) private var state
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(Formatting.bytes(state.totalOriginalBytes)) → \(Formatting.bytes(state.totalOutputBytes))")
                    .font(.callout)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                if state.savedFraction >= 0.005 {
                    Text(Formatting.reductionLabel(state.savedFraction))
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            if !state.isProcessing, let description = state.resultDescription {
                Text(description.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .contentShape(.rect)
        .overlay {
            if !isSnapshot && !state.isProcessing {
                DragOutArea(
                    fileURLs: state.resultURLs,
                    dragImage: state.items.first?.thumbnail,
                    onDragStarted: { state.dragOutStarted() },
                    onDragEnded: { success in state.dragOutEnded(success: success) }
                )
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Drags all files out at once.")
        .help("Drag out: all files at once")
    }
}

struct FileCard: View {
    let item: FileItem
    let showsDescription: Bool
    @Environment(AppState.self) private var state
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            mainRow
            if let result = item.result {
                QualityRow(item: item, result: result)
                    .padding(.leading, 56)
            }
        }
        .padding(10)
        .cardBackground()
    }

    private var mainRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 12) {
                ProgressThumbnail(item: item)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.result.map { $0.outputURL.lastPathComponent } ?? item.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    detail
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
            .overlay {
                if let result = item.result, !isSnapshot {
                    DragOutArea(
                        fileURLs: [result.outputURL],
                        dragImage: item.thumbnail,
                        onDragStarted: { state.dragOutStarted() },
                        onDragEnded: { success in state.dragOutEnded(success: success) },
                        onClick: { modifiers in
                            if modifiers.contains(.option) {
                                state.openComparison(for: result)
                            } else {
                                state.openPreview(for: result)
                            }
                        }
                    )
                    .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint(item.result == nil ? Text(verbatim: "") : Text("Drag into another app to share."))
            .help(
                item.result == nil
                    ? Text(verbatim: "")
                    : Text("Click: before/after · Drag out to share · ⌥-click: loupe with zoom · Space: Quick Look"))

            if item.state.isTerminal {
                Button {
                    state.remove(item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(.fill.tertiary, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove")
                .help("Remove")
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch item.state {
        case .finished(let result):
            HStack(spacing: 6) {
                Text(verbatim: "\(Formatting.bytes(result.originalBytes)) → \(Formatting.bytes(result.outputBytes))")
                    .monospacedDigit()
                if result.savedFraction >= 0.005 {
                    Text(Formatting.reductionLabel(result.savedFraction))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .contentTransition(.numericText())
            let merge = state.mergeInfos[item.sourceURL]
            if let merge {
                Text("\(merge.pageCount) pages from \(merge.sourceCount) files")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            let description = ResultDescription.describe([result], target: merge?.target ?? (showsDescription ? item.batch.target : nil))
            if let description {
                Text(description.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if result.notes.contains(.pdfA) {
                Text("Note: PDF/A conformance may no longer be valid")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let merge {
                ForEach(merge.notes.sorted { $0.rawValue < $1.rawValue }, id: \.self) { note in
                    Text(note.message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let saved = item.saved {
                Text(savedText(saved))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        case .failed(let error):
            Text(error.message)
                .font(.caption)
                .foregroundStyle(.orange)
        case .cancelled:
            Text("Cancelled").font(.caption).foregroundStyle(.secondary)
        case .downloading:
            Text("Downloading from iCloud").font(.caption).foregroundStyle(.secondary)
        case .queued, .running:
            Text("Shrinking…").font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension FileCard {
    func savedText(_ saved: SavedCopy) -> LocalizedStringResource {
        switch saved.mode {
        case .toFolder: "Saved in “\(saved.url.deletingLastPathComponent().lastPathComponent)”"
        default: "Saved next to the original: \(saved.url.lastPathComponent)"
        }
    }
}

struct ActionRow: View {
    let compact: Bool
    @Environment(AppState.self) private var state
    @Environment(\.isMenuWindow) private var isMenuWindow
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        VStack(spacing: 8) {
            actionButtons
            footer
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            Button {
                if isMenuWindow {
                    state.closeMenuWindow?()
                    state.shareFromMenu()
                } else {
                    state.share()
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionButtonStyle(prominent: !state.hasPastedResults))
            .background { if !isSnapshot && !isMenuWindow { ShareAnchorView() } }
            .help("Share with other apps")

            if !compact {
                Button {
                    state.mail()
                } label: {
                    Label("Email", systemImage: "envelope")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .help("New email with the files")
            }

            Button {
                state.copyResults()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionButtonStyle(prominent: state.hasPastedResults))
            .keyboardShortcut("c", modifiers: .command)
            .help("Copy (⌘C)")
        }
        .labelStyle(StackedLabelStyle())
        .controlSize(.large)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("Or drag the file out")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Show in Finder") { state.revealInFinder() }
                .buttonStyle(.borderless)
                .controlSize(.small)
            if compact {
                Button("Remove") { state.removeAll() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            } else {
                Button("Done") { state.finishSession() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            }
        }
    }
}

struct StackedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 3) {
            configuration.icon.font(.body).frame(height: 20)
            configuration.title.font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.vertical, 2)
    }
}

struct MailOfferView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(Formatting.bytes(state.totalOutputBytes)) in total – too large for many mailboxes.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    state.shrinkForMail()
                } label: {
                    Text("Shrink to 5 MB for email").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Text("As good as possible up to 5 MB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Attach as they are") { state.composeMail() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .cardBackground()
    }
}

struct ProgressThumbnail: View {
    let item: FileItem

    var body: some View {
        ZStack {
            Thumbnail(image: item.thumbnail)
                .frame(width: 44, height: 44)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
            if !item.state.isTerminal {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.black.opacity(0.25))
                Circle()
                    .stroke(.white.opacity(0.35), lineWidth: 3)
                    .frame(width: 26, height: 26)
                Circle()
                    .trim(from: 0, to: item.state.progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 26, height: 26)
                    .animation(.linear(duration: 0.2), value: item.state.progress)
            }
        }
        .frame(width: 44, height: 44)
        .overlay(alignment: .bottomTrailing) { statusBadge.offset(x: 4, y: 4) }
        .accessibilityElement()
        .accessibilityLabel(Text(item.name))
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: Text {
        switch item.state {
        case .downloading: Text("Downloading from iCloud")
        case .failed(let error): Text(error.message)
        default: Text(item.state.progress, format: .percent.precision(.fractionLength(0)))
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.state {
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.white, .orange)
        case .downloading:
            Image(systemName: "icloud.and.arrow.down.fill").foregroundStyle(.white, .blue)
        default:
            EmptyView()
        }
    }
}

struct Thumbnail: View {
    let image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Rectangle()
                .fill(.fill.tertiary)
                .overlay {
                    Image(systemName: "photo.artframe")
                        .foregroundStyle(.secondary)
                }
        }
    }
}

struct PasswordRow: View {
    let item: FileItem
    @Environment(AppState.self) private var state
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(
                    item.state == .failed(.wrongPassword) ? "Wrong password for “\(item.name)”" : "“\(item.name)” is password protected")
            } icon: {
                Image(systemName: "lock.doc.fill")
            }
            .font(.caption)
            .lineLimit(1)
            HStack {
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
                Button("Open", action: submit)
                    .disabled(password.isEmpty)
            }
            .controlSize(.small)
        }
        .padding(10)
        .cardBackground()
    }

    private func submit() {
        guard !password.isEmpty else { return }
        state.unlock(item.id, password: password)
        password = ""
    }
}

struct ShareAnchorView: NSViewRepresentable {
    @Environment(AppState.self) private var state

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        state.shareAnchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        state.shareAnchor = view
    }
}

extension EnvironmentValues {
    @Entry var isSnapshot = false
}

struct ActionButtonStyle: PrimitiveButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        if prominent {
            Button(configuration).buttonStyle(.borderedProminent)
        } else {
            Button(configuration).buttonStyle(.bordered)
        }
    }
}

struct QualityRow: View {
    let item: FileItem
    let result: JobResult
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let level = result.level {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(level.color)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(level.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("Quality: \(Text(level.title))"))
                    if result.passThrough == nil {
                        Button("Compare") { state.openPreview(for: result) }
                            .buttonStyle(.link)
                            .font(.caption2)
                            .help("View original and result side by side")
                    }
                }
            }
            FormatRow(item: item, result: result)
            if let alternative = result.alternative, !state.isProcessing {
                let swappedBack = state.swappedItems.contains(item.id)
                if result.offersBetterQuality || swappedBack {
                    Button {
                        state.swapQuality(item.id)
                    } label: {
                        Text(swapTitle(alternative, swappedBack: swappedBack))
                            .font(.caption)
                    }
                    .buttonStyle(.link)
                    if let limit = state.targetLimit(for: item), let total = state.totalAfterSwap(for: item), total > limit, !swappedBack {
                        Text("Then over \(Formatting.bytes(limit))")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private func swapTitle(_ alternative: ResultAlternative, swappedBack: Bool) -> LocalizedStringResource {
        swappedBack
            ? "Use smaller version (\(Formatting.bytes(alternative.outputBytes)))"
            : "Use better quality (\(Formatting.bytes(alternative.outputBytes)))"
    }
}

struct FormatRow: View {
    let item: FileItem
    let result: JobResult
    @Environment(AppState.self) private var state

    var body: some View {
        let converted = result.passThrough == nil && result.outputKind != result.sourceKind
        let undo = state.formatUndo[item.sourceURL]
        let keptSmaller = result.notes.contains(.webpWouldBeLarger)
        if converted || undo != nil || keptSmaller {
            HStack(spacing: 8) {
                if keptSmaller {
                    Text("\(result.outputKind.displayName) kept – WebP would be larger")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help("For this image WebP is larger at the same quality, so it stays \(result.outputKind.displayName).")
                }
                if converted {
                    Text(verbatim: "\(result.sourceKind.displayName) → \(result.outputKind.displayName)")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.15), in: .capsule)
                        .help(Text(Self.explanation(for: result)))
                        .accessibilityLabel(
                            Text(
                                "Converted from \(result.sourceKind.displayName) to \(result.outputKind.displayName): \(Text(Self.explanation(for: result)))"
                            ))
                }
                if converted && state.canKeepOriginalFormat(result) && !state.isProcessing {
                    Button("Keep original format") { state.keepOriginalFormat(item.id) }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help("Compress again, but as \(result.sourceKind.displayName)")
                }
                if let undo, let previous = undo.result, !state.isProcessing {
                    Button("Back to \(previous.outputKind.displayName) (\(Formatting.bytes(previous.outputBytes)))") {
                        state.undoKeepOriginal(item.id)
                    }
                    .buttonStyle(.link)
                    .font(.caption2)
                }
            }
        }
    }

    static func explanation(for result: JobResult) -> LocalizedStringResource {
        switch (result.sourceKind, result.outputKind) {
        case (_, .webp): "Saved as WebP for websites"
        case (.gif, .png): "Still image, much smaller as PNG"
        case (.tiff, .png), (.bmp, .png): "Converted losslessly, much smaller"
        case (_, .png): "PNG because the image has transparency or is a graphic"
        case (.heic, .jpeg), (.webp, .jpeg): "JPEG so every mail app can open it"
        case (_, .jpeg): "Photo without transparency, so JPEG"
        default: "Converted because it gets much smaller"
        }
    }
}
