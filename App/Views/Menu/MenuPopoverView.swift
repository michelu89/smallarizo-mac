import CoreEngine
import SwiftUI

struct MenuPopoverView: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(AppState.self) private var state
    @Namespace private var namespace
    @State private var window: NSWindow?

    private func closeThen(_ action: @escaping @MainActor () -> Void) {
        Log.menu.info("menu action")
        window?.orderOut(nil)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            action()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Smallarizo")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }

            Button {
                closeThen { state.chooseFilesThenGoal() }
            } label: {
                Label("Choose files…", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut("o", modifiers: .command)

            if state.items.isEmpty {
                Text("Or simply drag images and PDFs to the handle at the screen edge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ResultsView(focus: namespace, compact: true)
            }

            HistorySection()

            Divider()
            HStack {
                Button("Settings…") {
                    closeThen { SettingsPresenter.show(openSettings) }
                }
                .keyboardShortcut(",", modifiers: .command)
                Spacer()
                if state.settings.lifetimeSavedBytes > 0 {
                    Text("\(Formatting.bytes(Int(state.settings.lifetimeSavedBytes))) saved")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .help("This is how much space Smallarizo has saved you so far.")
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 320)
        .background(WindowReader(window: $window))
        .onAppear { state.reloadHistory() }
        .environment(\.isMenuWindow, true)
        .onChange(of: window) { _, newWindow in
            state.closeMenuWindow = { [weak newWindow] in newWindow?.orderOut(nil) }
        }
    }
}

@MainActor
enum SettingsPresenter {
    static func show(_ openSettings: OpenSettingsAction) {
        NSApp.activate()
        openSettings()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            let settingsWindow = NSApp.windows.first {
                $0.identifier?.rawValue.contains("Settings") == true || $0.identifier?.rawValue.contains("settings") == true
            }
            settingsWindow?.makeKeyAndOrderFront(nil)
            settingsWindow?.orderFrontRegardless()
            Log.menu.info("settings shown: \(settingsWindow != nil)")
        }
    }
}

struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { window = view.window }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if window !== view.window {
            DispatchQueue.main.async { window = view.window }
        }
    }
}

extension EnvironmentValues {
    @Entry var isMenuWindow = false
}
