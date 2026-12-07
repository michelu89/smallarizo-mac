import AppIntents
import CoreEngine
import Foundation
import UniformTypeIdentifiers

enum PresetEntity: String, AppEnum {
    case auto, customSize, smallest

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Goal"
    static let caseDisplayRepresentations: [PresetEntity: DisplayRepresentation] = [
        .auto: "Automatic",
        .customSize: "Fit to size",
        .smallest: "Tiny",
    ]

    var goal: Goal { Goal(rawValue: rawValue) ?? .auto }
}

struct CompressImagesIntent: AppIntent {
    static let title: LocalizedStringResource = "Shrink images"
    static let description = IntentDescription(
        "Shrinks images with Smallarizo – completely offline, originals stay untouched.")
    static let openAppWhenRun = false

    @Parameter(title: "Images", supportedContentTypes: [.jpeg, .png, .heic, .heif, .webP, .pdf])
    var files: [IntentFile]

    @Parameter(title: "Goal", default: .auto)
    var preset: PresetEntity

    @Parameter(title: "Size limit in MB", description: "Only for “Fit to size”.", default: 2)
    var targetMB: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Shrink \(\.$files) (\(\.$preset))") {
            \.$targetMB
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Inbox", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var inputs: [URL] = []
        for (index, file) in files.enumerated() {
            let safe = URL(fileURLWithPath: file.filename).lastPathComponent
            let name = safe.isEmpty || safe == "/" || safe.hasPrefix(".") ? "Image \(index + 1)" : safe
            let url = folder.appendingPathComponent(name)
            try file.data.write(to: url)
            inputs.append(url)
        }

        let intake = FileIntake().resolve(inputs)
        let scheduler = AppState.sharedScheduler
        var outputs: [IntentFile] = []
        let target = TargetSizeChoice.custom.bytes(customMB: targetMB)
        for await event in scheduler.run(Job.batch(from: intake.items, goal: preset.goal, customTargetBytes: target)) {
            if case .finished(let result) = event {
                outputs.append(IntentFile(fileURL: result.outputURL, filename: result.outputURL.lastPathComponent))
            }
        }
        return .result(value: outputs)
    }
}

struct SmallarizoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CompressImagesIntent(),
            phrases: ["Shrink images with \(.applicationName)", "Compress with \(.applicationName)"],
            shortTitle: "Shrink images",
            systemImageName: "rectangle.compress.vertical"
        )
    }
}
