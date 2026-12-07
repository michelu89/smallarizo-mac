import AppKit
import PDFKit
import SwiftUI

struct LoupeView: View {
    let originalURL: URL
    let resultURL: URL
    var allowsZoom = true

    enum Zoom: String, CaseIterable, Identifiable {
        case fit, actual, double
        var id: String { rawValue }
        var title: LocalizedStringResource {
            switch self {
            case .fit: "Fit"
            case .actual: "100%"
            case .double: "200%"
            }
        }
    }

    @State private var original: NSImage?
    @State private var result: NSImage?
    @State private var split: Double = 0.5
    @State private var zoom: Zoom = .fit
    @State private var showsZoom = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Original").font(.callout.weight(.semibold))
                Spacer()
                if allowsZoom || showsZoom {
                    Picker("Zoom", selection: $zoom) {
                        ForEach(Zoom.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                if !allowsZoom {
                    Button {
                        showsZoom.toggle()
                        if !showsZoom { zoom = .fit }
                    } label: {
                        Label(
                            showsZoom ? "Fit" : "Loupe",
                            systemImage: showsZoom ? "minus.magnifyingglass" : "plus.magnifyingglass")
                    }
                    .help("Zoom to 100 % or 200 % with the loupe")
                }
                Spacer()
                Text("Result").font(.callout.weight(.semibold))
            }
            .padding(12)

            GeometryReader { geometry in
                let size = displaySize(in: geometry.size)
                ScrollView([.horizontal, .vertical]) {
                    comparison(size: size)
                        .frame(width: max(size.width, geometry.size.width), height: max(size.height, geometry.size.height))
                }
            }
            .background(.background.secondary)

            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.below.rectangle")
                    .foregroundStyle(.secondary)
                Slider(value: $split, in: 0...1)
                    .accessibilityLabel("Divider")
                    .accessibilityValue(Text(split, format: .percent.precision(.fractionLength(0))))
            }
            .padding(12)
        }
        .frame(minWidth: 640, minHeight: 480)
        .task {
            let urls = (originalURL, resultURL)
            let loaded = await Background.run {
                (ImageBox(Self.previewImage(urls.0)), ImageBox(Self.previewImage(urls.1)))
            }
            original = loaded.0.image
            result = loaded.1.image
        }
    }

    nonisolated static func previewImage(_ url: URL) -> NSImage? {
        guard url.pathExtension.lowercased() == "pdf" else { return NSImage(contentsOf: url) }
        guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        let scale = 2000 / max(bounds.width, bounds.height, 1)
        return page.thumbnail(of: NSSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
    }

    private func pixelSize(_ image: NSImage?) -> CGSize {
        guard let rep = image?.representations.first else { return CGSize(width: 1, height: 1) }
        return CGSize(width: max(rep.pixelsWide, 1), height: max(rep.pixelsHigh, 1))
    }

    private func displaySize(in available: CGSize) -> CGSize {
        let pixels = pixelSize(original)
        switch zoom {
        case .fit:
            let factor = min(available.width / pixels.width, available.height / pixels.height, 1 / displayScale * 2)
            return CGSize(width: pixels.width * factor, height: pixels.height * factor)
        case .actual:
            return CGSize(width: pixels.width / displayScale, height: pixels.height / displayScale)
        case .double:
            return CGSize(width: pixels.width / displayScale * 2, height: pixels.height / displayScale * 2)
        }
    }

    @ViewBuilder
    private func comparison(size: CGSize) -> some View {
        let interpolation: Image.Interpolation = zoom == .double ? .none : .high
        ZStack(alignment: .topLeading) {
            if let original {
                Image(nsImage: original).resizable().interpolation(interpolation)
                    .frame(width: size.width, height: size.height)
            }
            if let result {
                Image(nsImage: result).resizable().interpolation(interpolation)
                    .frame(width: size.width, height: size.height)
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: size.width * (1 - split))
                    }
            }
            Rectangle()
                .fill(.white)
                .frame(width: 2, height: size.height)
                .shadow(radius: 2)
                .offset(x: size.width * split - 1)
                .accessibilityHidden(true)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in split = min(max(value.location.x / size.width, 0), 1) }
        )
        .accessibilityElement()
        .accessibilityLabel("Before/after comparison")
    }
}

struct PDFComparisonView: View {
    let originalURL: URL
    let resultURL: URL
    @State private var sync = PDFSync()

    var body: some View {
        HStack(spacing: 1) {
            VStack(spacing: 4) {
                Text("Original").font(.callout.weight(.semibold))
                SyncedPDFView(url: originalURL, sync: sync, role: .original)
            }
            VStack(spacing: 4) {
                Text("Result").font(.callout.weight(.semibold))
                SyncedPDFView(url: resultURL, sync: sync, role: .result)
            }
        }
        .padding(8)
        .frame(minWidth: 820, minHeight: 560)
    }
}

@MainActor
final class PDFSync {
    enum Role { case original, result }
    weak var original: PDFView?
    weak var result: PDFView?
    private var isApplying = false
    private var tokens: [any NSObjectProtocol] = []

    isolated deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
    }

    func register(_ view: PDFView, as role: Role) {
        if role == .original { original = view } else { result = view }
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged] {
            tokens.append(
                NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self, weak view] _ in
                    MainActor.assumeIsolated {
                        guard let view else { return }
                        self?.mirror(from: view)
                    }
                })
        }
    }

    private func mirror(from source: PDFView) {
        guard !isApplying, let target = source === original ? result : original else { return }
        isApplying = true
        defer { isApplying = false }
        if target.scaleFactor != source.scaleFactor { target.scaleFactor = source.scaleFactor }
        if let page = source.currentPage, let index = source.document?.index(for: page),
            let targetPage = target.document?.page(at: index), target.currentPage != targetPage
        {
            target.go(to: targetPage)
        }
    }
}

struct SyncedPDFView: NSViewRepresentable {
    let url: URL
    let sync: PDFSync
    let role: PDFSync.Role

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        sync.register(view, as: role)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}

@MainActor
final class LoupeWindowController {
    private var windows: [NSWindow] = []

    func showPDF(original: URL, result: URL) {
        present(NSHostingView(rootView: PDFComparisonView(originalURL: original, resultURL: result)), title: result.lastPathComponent)
    }

    func show(original: URL, result: URL) {
        present(NSHostingView(rootView: LoupeView(originalURL: original, resultURL: result)), title: result.lastPathComponent)
    }

    func showPreview(original: URL, result: URL) {
        present(
            NSHostingView(rootView: LoupeView(originalURL: original, resultURL: result, allowsZoom: false)),
            title: result.lastPathComponent)
    }

    private func present(_ content: NSView, title: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        window.title = String(localized: "Comparison – \(title)")
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.center()
        windows.removeAll { !$0.isVisible }
        windows.append(window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
