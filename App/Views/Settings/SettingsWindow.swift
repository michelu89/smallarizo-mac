import CoreEngine
import DropKit
import ServiceManagement
import Storage
import SwiftUI

struct SettingsWindow: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Saving", systemImage: "folder") { SaveSettings() }
            Tab("About", systemImage: "info.circle") { AboutSettings() }
        }
        .frame(width: 520)
    }
}

struct GeneralSettings: View {
    @Environment(AppState.self) private var state
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?

    var body: some View {
        Form {
            Section {
                panelRows
                languageRows
                startupRows
            }
            screenshotSection
            mailSection
        }
        .formStyle(.grouped)
        .frame(minHeight: 380)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    @ViewBuilder private var panelRows: some View {
        @Bindable var state = state
        Toggle("Show drop zone while dragging", isOn: $state.autoShowPanel)
        Text(
            "As soon as you drag an image, PDF or folder, the drop area slides out at the chosen position. Other files don't trigger it."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        LabeledContent("Where it appears") {
            PanelPositionPicker(selection: $state.panelPosition)
        }
        Picker("Screen", selection: $state.screenMode) {
            Text("With the mouse").tag(PanelScreenMode.followMouse)
            Text("Main screen").tag(PanelScreenMode.main)
        }
        Text(
            state.screenMode == .followMouse
                ? "Drop area and handle appear on the screen where you drag."
                : "Drop area and handle stay on the screen with the menu bar."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Toggle("Show handle at the edge", isOn: $state.showsEdgeHandle)
        Text("A slim handle shows where the drop area slides out. Clicking it opens or closes it.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var languageRows: some View {
        @Bindable var settings = state.settings
        Picker("Language", selection: $settings.appLanguage) {
            Text("Same as system").tag(AppLanguage.system)
            Text(verbatim: "Deutsch").tag(AppLanguage.de)
            Text(verbatim: "English").tag(AppLanguage.en)
        }
        if settings.needsRestartForLanguage {
            HStack {
                Text("Takes effect after Smallarizo restarts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Restart now") { state.restartApp() }
                    .controlSize(.small)
            }
        }
        Button("Change in System Settings …") { state.openLanguageSystemSettings() }
            .buttonStyle(.link)
            .font(.caption)
    }

    @ViewBuilder private var startupRows: some View {
        @Bindable var settings = state.settings
        Toggle("Open at login", isOn: $launchAtLogin)
            .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
        if let launchError {
            Text(launchError).font(.caption).foregroundStyle(.secondary)
        }
        Picker("Keyboard shortcut for the drop zone", selection: $settings.hotKey) {
            ForEach(HotKeyChoice.allCases) { Text($0.title).tag($0) }
        }
        .onChange(of: settings.hotKey) { _, _ in
            (NSApp.delegate as? AppDelegate)?.applyHotKey()
        }
    }

    private var screenshotSection: some View {
        let settings = state.settings
        return Section("Screenshots") {
            Toggle(
                "New screenshots: offer at the edge",
                isOn: Binding(
                    get: { settings.autoScreenshots },
                    set: { on in
                        if on { state.screenshotWatcher?.enable() } else { state.screenshotWatcher?.disable(note: nil) }
                    }
                ))
            Text(
                "New screenshots are compressed with “Automatic” and briefly offered at the screen edge. The original stays unchanged. Smallarizo only reads the chosen folder for this – never the clipboard."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            if settings.autoScreenshots, let folder = state.screenshotWatcher?.folder {
                LabeledContent("Folder") {
                    HStack {
                        Text(folder.path(percentEncoded: false)).font(.caption).lineLimit(1).truncationMode(.middle)
                        Button("Change…") { state.screenshotWatcher?.enable() }
                    }
                }
            }
        }
    }

    private var mailSection: some View {
        @Bindable var settings = state.settings
        return Section("Email") {
            TextField("Prefill recipient (optional)", text: $settings.mailRecipient, prompt: Text("name@example.com"))
                .textContentType(.emailAddress)
            Text("Filled into the new email when you press “Email” below a result.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

struct SaveSettings: View {
    @Environment(AppState.self) private var state
    @State private var removedCount: Int?

    var body: some View {
        Form {
            saveLocationSection
            fileFormatSection
            targetSizeSection
            locationSection
        }
        .formStyle(.grouped)
        .frame(minHeight: 380)
        .onAppear {
            state.saveOptions.load()
        }
    }

    private var customStep: Double {
        state.settings.customTargetMB < 1 ? 0.1 : (state.settings.customTargetMB < 10 ? 0.5 : 5)
    }

    private var saveLocationSection: some View {
        @Bindable var settings = state.settings
        return Section {
            Picker("Save location", selection: $settings.saveMode) {
                Text("Keep ready to drag out only").tag(SaveMode.temporaryOnly)
                Text("Save next to the original (-small)").tag(SaveMode.nextToOriginal)
                Text("Save to folder").tag(SaveMode.toFolder)
            }
            if settings.saveMode == .toFolder {
                LabeledContent("Destination folder") {
                    HStack {
                        if let folder = state.saveOptions.outputFolder {
                            Text(folder.path(percentEncoded: false)).font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                        Button(state.saveOptions.outputFolder == nil ? "Choose folder…" : "Change…") {
                            state.saveOptions.chooseOutputFolder()
                        }
                    }
                }
            }
            if settings.saveMode == .nextToOriginal {
                LabeledContent("Allowed folders") {
                    VStack(alignment: .trailing) {
                        ForEach(state.saveOptions.grantedFolders, id: \.self) {
                            Text($0.path(percentEncoded: false)).font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                        HStack {
                            Button("Add folder…") { state.saveOptions.grantFolderAccess() }
                            if !state.saveOptions.grantedFolders.isEmpty {
                                Button("Remove all") { state.saveOptions.revokeFolderAccess() }
                            }
                        }
                    }
                }
                Text("If a file is not in an allowed folder, Smallarizo asks once.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var fileFormatSection: some View {
        @Bindable var settings = state.settings
        return Section("File format") {
            Picker("Output format", selection: $settings.outputPreference) {
                ForEach(OutputPreference.allCases) { preference in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(preference.title)
                        Text(preference.caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .tag(preference)
                }
            }
            .pickerStyle(.radioGroup)
            FormatPreview(preference: settings.outputPreference)
        }
    }

    private var targetSizeSection: some View {
        @Bindable var settings = state.settings
        return Section("Size limit") {
            LabeledContent("Custom size for “Fit to size”") {
                Stepper(value: $settings.customTargetMB, in: 0.1...100, step: customStep) {
                    Text(Formatting.bytes(TargetSizeChoice.custom.bytes(customMB: settings.customTargetMB))).monospacedDigit()
                }
            }
        }
    }

    private var locationSection: some View {
        let settings = state.settings
        return Section("Location") {
            LabeledContent("Results") {
                FolderLink(url: ResultStore.defaultRoot)
            }
            switch settings.saveMode {
            case .toFolder:
                if let folder = state.saveOptions.outputFolder {
                    LabeledContent("Also saved in") { FolderLink(url: folder) }
                }
            case .nextToOriginal:
                Text("Also next to each original, with “-small” in the name.")
                    .font(.caption).foregroundStyle(.secondary)
            case .temporaryOnly:
                EmptyView()
            }
            Text("Results are deleted after 24 hours; the folder stays under 2 GB.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Delete results now") {
                    Task { removedCount = await state.deleteAllResults() }
                }
                if let removedCount {
                    Text("\(removedCount) removed").foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AboutSettings: View {
    @Environment(AppState.self) private var state
    @State private var showsLicenses = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        Form {
            Section {
                Label(
                    "Smallarizo works completely offline. Your images never leave this Mac, and your originals are never changed, moved or deleted.",
                    systemImage: "lock.shield"
                )
                .foregroundStyle(.secondary)
                LabeledContent("Version", value: version)
                LabeledContent("License") { Text(verbatim: "Smallarizo – \(LicenseEntry.ownLicense)") }
                HStack {
                    Button("Open-source licences") { showsLicenses = true }
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 380)
        .sheet(isPresented: $showsLicenses) { LicensesView() }
    }
}

struct LicenseEntry: Decodable, Identifiable, Hashable {
    struct Section: Decodable, Hashable {
        let kind: String
        let detail: String?
        let text: String

        var title: LocalizedStringResource {
            switch kind {
            case "acknowledgement": "Required notice"
            case "notice": "Notice (NOTICE)"
            case "patents": "Patents (PATENTS)"
            case "bundled": "Bundled library \(detail ?? "")"
            default: detail.map { "License (\($0))" } ?? "License"
            }
        }
    }

    let name: String
    let version: String
    let license: String
    let copyright: [String]
    let sections: [Section]
    var id: String { name }

    var fullText: String { sections.map(\.text).joined(separator: "\n\n") }

    static let ownLicense = "GPL-3.0"
    static let ownCopyright = "Copyright © 2026 michelu89"

    static func own(bundle: Bundle = .main) -> LicenseEntry? {
        guard let url = bundle.url(forResource: "License", withExtension: "txt"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return LicenseEntry(
            name: "Smallarizo", version: version, license: ownLicense, copyright: [ownCopyright],
            sections: [Section(kind: "license", detail: ownLicense, text: text)])
    }
}

struct LicensesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection: LicenseEntry?
    @State private var query = ""

    static let entries: [LicenseEntry] = {
        guard let url = Bundle.main.url(forResource: "ThirdPartyLicenses", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return [] }
        let thirdParty = (try? JSONDecoder().decode([LicenseEntry].self, from: data)) ?? []
        return [LicenseEntry.own()].compactMap { $0 } + thirdParty
    }()

    private var filtered: [LicenseEntry] {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return Self.entries }
        return Self.entries.filter { $0.name.localizedCaseInsensitiveContains(term) || $0.license.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        NavigationSplitView {
            List(filtered, selection: $selection) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).lineLimit(1)
                    Text(verbatim: entry.license).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.vertical, 2)
                .tag(entry)
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search")
            .overlay {
                if Self.entries.isEmpty {
                    ContentUnavailableView(
                        "No third-party libraries",
                        systemImage: "checkmark.seal",
                        description: Text("This version uses Apple system frameworks only.")
                    )
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let selection {
                LicenseDetail(entry: selection)
            } else {
                ContentUnavailableView("Select a component", systemImage: "text.page")
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear { if selection == nil { selection = Self.entries.first } }
    }
}

struct LicenseDetail: View {
    let entry: LicenseEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.bottom, 16)
                ForEach(Array(entry.sections.enumerated()), id: \.offset) { _, section in
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(verbatim: section.text)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 16)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .id(entry.id)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.name)
                .font(.title2.weight(.semibold))
            HStack(spacing: 8) {
                Text(verbatim: entry.version)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text(verbatim: entry.license)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.fill.tertiary, in: .capsule)
            }
            if !entry.copyright.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(entry.copyright, id: \.self) { line in
                        Text(verbatim: line)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

struct FolderLink: View {
    let url: URL

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: Self.display(url))
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(url.path(percentEncoded: false))
            Button("Show in Finder") { Self.reveal(url) }
                .controlSize(.small)
        }
    }

    static var realHome: String {
        guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: dir)
    }

    static func display(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let home = realHome
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    static func reveal(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}

extension OutputPreference {
    var title: LocalizedStringResource {
        switch self {
        case .automatic: "Automatic (recommended)"
        case .keepOriginal: "Keep file format"
        case .webp: "Save as WebP for websites"
        }
    }

    var caption: LocalizedStringResource {
        switch self {
        case .automatic: "Picks the smallest suitable format. TIFF and BMP become PNG or JPEG."
        case .keepOriginal: "Every file keeps its format. Saves less."
        case .webp: "Smallest files for websites. Not every app opens WebP."
        }
    }

    var examples: [(LocalizedStringResource, LocalizedStringResource)] {
        switch self {
        case .automatic:
            [("TIFF photo", "JPEG"), ("PNG with transparency", "PNG"), ("Animated GIF", "stays GIF")]
        case .keepOriginal:
            [("TIFF photo", "TIFF"), ("PNG with transparency", "PNG"), ("Animated GIF", "stays GIF")]
        case .webp:
            [("TIFF photo", "WebP (or JPEG if smaller)"), ("PNG with transparency", "WebP"), ("Animated GIF", "stays GIF")]
        }
    }
}

struct FormatPreview: View {
    let preference: OutputPreference
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            grid
                .id(preference)
                .transition(.opacity)
        }
        .animation(reduceMotion ? nil : Design.Motion.standard, value: preference)
        .accessibilityLabel(Text("Examples"))
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
            ForEach(Array(preference.examples.enumerated()), id: \.offset) { _, example in
                GridRow {
                    Text(example.0)
                    Image(systemName: "arrow.forward")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text(example.1)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
