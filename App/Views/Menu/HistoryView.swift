import DropKit
import ImageEngine
import Storage
import SwiftUI

struct HistorySection: View {
    @Environment(AppState.self) private var state
    @State private var isExpanded = false

    var body: some View {
        let entries = state.history
        DisclosureGroup(isExpanded: $isExpanded) {
            if entries.isEmpty {
                Text("Nothing compressed yet. Results from the last 24 hours appear here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(entries) { entry in
                            HistoryRow(entry: entry)
                        }
                    }
                }
                .frame(maxHeight: 220)
                Button("Clear history", role: .destructive) { state.clearHistory() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        } label: {
            Label("History (24 hours)", systemImage: "clock.arrow.circlepath")
                .font(.subheadline)
        }
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 8) {
            Thumbnail(image: thumbnail)
                .frame(width: 28, height: 28)
                .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.sourceName).font(.caption).lineLimit(1)
                Text(verbatim: "\(Formatting.bytes(entry.originalBytes)) → \(Formatting.bytes(entry.outputBytes))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(entry.date, style: .relative)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(4)
        .contentShape(.rect)
        .overlay {
            DragOutArea(fileURLs: [entry.outputURL], dragImage: thumbnail, onDragEnded: { _ in })
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Drag into another app to share.")
        .task(id: entry.id) {
            let url = entry.outputURL
            let image = await Background.run { Thumbnailer.thumbnail(for: url, maxPixelSize: 64) }
            thumbnail = image.map(NSImage.init)
        }
    }
}
