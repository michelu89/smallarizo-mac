# Smallarizo – Architecture

## Modules

| Module | Contents | AppKit allowed? |
|---|---|---|
| **App** (Xcode target) | SwiftUI interface, `AppState`, panel control, sharing/email, settings, services/“Open With”, screenshot watcher | yes |
| **DropKit** | AppKit building blocks: `FloatingPanel`, `DragMonitor`, `DropTargetView`/`DragOutView`, `DropReader` (file URLs, file promises, image data) | yes |
| **CoreEngine** | Models (`Job`, `Goal`, `JobResult`, `ImageKind`), `FileIntake`, `JobScheduler` (actor), `EngineRouter`, `QualityGuard` (SSIM), pure decisions (`ResultDescription`, `TargetSizeChoice`, `ScreenshotWatchPolicy`, `BurstBatcher`), `BlockingWork`, `CloudFiles` | no |
| **ImageEngine** | JPEG/PNG/HEIC/WebP/TIFF/BMP/GIF/AVIF/JPEG XL and SVG: decoding, analysis, screenshot detection, palette (`PaletteQuantizer`, `IndexedPNG`), target size search, `ImageWriter`, `SVGEngine`/`SVGMinifier`, bridges to libwebp/oxipng | no |
| **PDFEngine** | PDFKit preflight, qpdf via the C++ shim `CBridges`; `PDFMerger` combines originals (PDF pages and images as single pages) with PDFKit/CoreGraphics, then the normal PDF path runs once | no |
| **Storage** | `ResultStore`, `Cleanup`, `HistoryStore`, `BookmarkStore`, `OriginalWriter` (stage as a hidden file, verify with `ResultVerifier`, then move to a free name – originals are never touched), `DiskSpace` | no |
| **TestSupport** | test images/PDFs generated in code (tests only) | – |

Third-party libraries (libwebp, oxipng, qpdf with libjpeg-turbo) are static XCFrameworks in `Vendor/`, built by `Scripts/build-all.sh` from pinned upstream versions (`Scripts/versions.env`). They are only linked when the XCFramework exists.

## Folder layout

Folders group files by responsibility; they are not modules. Xcode uses synchronized folders and SwiftPM picks up subfolders, so moving a file needs no project change. Tests mirror the source folders.

| Place | Folder | Contents |
|---|---|---|
| App | (root) | `SmallarizoApp`, `AppDelegate` |
| | `State/` | `AppState` and its extensions, `AppSettings`, `Models`, `SaveOptions` |
| | `Panel/` | `PanelController`, `PanelMachine` |
| | `Services/` | mail routing, screenshot watcher, hot key, Finder service/“Open With”, Shortcuts intents |
| | `Views/Panel`, `Views/Results`, `Views/Settings`, `Views/Menu`, `Views/Loupe` | SwiftUI views by surface |
| | `Support/` | design tokens, `Background`, `AsyncLimiter`, file panels, small extensions |
| CoreEngine | `Jobs/` | `Job`, `JobScheduler`, `Engine`, `EngineRouter`, `BlockingWork` |
| | `Goals/`, `Quality/`, `Formats/`, `Intake/` | `Goal`; `QualityGuard`, `ResultDescription`; `ImageKind`, color spaces, `OutputName`; `FileIntake`, `CloudFiles`, `ScreenshotWatchPolicy` |
| ImageEngine | `Codecs/`, `Engine/`, `Analysis/`, `Metadata/`, `SVG/` | encoders/decoders and palette; `ImageEngine`, `TargetSizeSearch`; analysis, screenshot detection, thumbnails; `MetadataSanitizer`; SVG |
| PDFEngine | `Compression/`, `Merge/` | `PDFEngine`, `PDFPreflight`; `PDFMerger` |
| Storage | `Results/`, `History/`, `Infrastructure/` | `ResultStore`, `ResultVerifier`, `Cleanup`; `HistoryStore`; bookmarks, `OriginalWriter`, `DiskSpace`, logging |

## Data flow

```
Drop / service / Open With / Choose files / screenshot / ⌘V
        │
        ▼
AppState.start(urls, goal) ──► FileIntake (background) ──► Job.batch (budget split)
        │
        ▼
JobScheduler.run(jobs) ──► EngineRouter ──► ImageEngine / PDFEngine / SVGEngine ──► ResultStore (tmp/Results/<UUID>/)
        │  AsyncStream<JobEvent>
        ▼
AppState.apply(event) ──► file cards, result summary, save options (SaveOptions), history
```

All entry points (drop, Finder service, “Open With”, file picker, screenshots, paste) take the same path (`askForGoal` → `choose` → `start`, or `receiveDrop` → `start`).

- Every batch runs through `AppState.launch`, which counts it until its intake and jobs are done; the panel only reports “finished” when no batch is left. A cancelled batch adds no cards and drops its pasted copies.
- Screenshots that arrive while the goal choice or the merge setup is open wait and start afterwards.
- Pasted images, file promises and merged PDFs live in `tmp/Inbox/<UUID>/`. A copy is deleted as soon as no card, pending goal choice or undo still uses it (card removed, goal choice left, session finished, batch stopped early); launch still removes anything older than 24 hours. Such temporary originals are never saved “next to the original”; a chosen output folder works as usual.
- A source path is reserved from the end of its intake until its card exists, so the same file dropped twice at once is processed once. File intake stops when its batch is cancelled and does not follow symlinked folders.
- Removing a card deletes its result, its better-quality alternative, the result kept for “Back to …” and its history entry; finishing the session keeps the history. Removals wait a short delay; on quit the app first waits for pending saves, then performs the remaining removals.
- `Cleanup.enforceSizeCap` never removes result folders that are still shown as cards.
- Every card keeps the `Job` it came from. Unlock, “Keep original format”, the better-quality version and “Shrink to 5 MB for email” rerun that job in place (same budget share and target; email splits a new 5 MB budget) through `AppState.rerun`. A cancelled or failed rerun brings the previous result back; for email it also brings back the previous batch goal and target.
- A result becomes the chosen one in one place (`makeChosen`): it is saved first, the replaced saved copy is overwritten or removed only afterwards, savings change by the difference and the card keeps one history entry. Swapping the quality, keeping the format, undoing it and shrinking for email therefore keep one saved copy per card instead of adding “-small 2”.
- The save destination is asked for at most once per batch; a declined folder choice or denied folder access is remembered until the next batch. The card names the place a copy was really saved to.

## Panel state machine

`PanelMachine` (pure, tested in `PanelMachineTests`) has exactly one state at a time:
`hidden`, `dropZone`, `choosingGoal`, `working`, `results`, `addingMore`, `mergeSetup`, `mailOffer`.
Events (`dragBegan`, `dropped`, `jobsFinished`, `closePressed`, `mailPressed`, `idleTimeout`, …) are fed in through `AppState.send(_:)`; `PanelController.sync` shows or hides the window accordingly. No other code sets visibility directly.

The panel is a fixed-size, non-activating window; the SwiftUI content animates inside it and mouse events pass through outside the visible area.

## Concurrency

- Swift 6 with strict checking. UI state is `@MainActor`.
- `JobScheduler` is an actor and one pool for the whole app (`AppState.sharedScheduler`, also used by the Shortcuts intent): its concurrency slots and memory counter are shared by every `run`, limited by the core count and a memory budget based on the measured footprint; the baseline footprint is measured again whenever nothing runs. Better-quality versions run in a background lane that only takes a slot when no batch is waiting.
- Saving (copy, verification, move), history writes, the screenshot folder listing and size checks, and writing pasted image data run off the main actor; security-scoped access wraps the background work. Thumbnails load at most three at a time.
- Blocking C libraries (libwebp, oxipng, qpdf) run through `BlockingWork` on their own dispatch queue, not in the Swift thread pool.
- Blocking file/ImageIO/PDFKit work from the app runs structured through `Background.run` (`@concurrent`); cancellation is passed on. Only pure cleanup work runs detached on purpose.
- `@unchecked Sendable` only where justified (immutable CGImage/property lists, lock-protected storage).

## Errors and diagnostics

- Engine errors are typed (`CompressionError`); user-facing texts live in one place (`CompressionError.message`, `ResultDescription.text`).
- Logging uses `os.Logger`, subsystem `app.smallarizo.mac`, categories `panel`, `jobs`, `sharing`, `menu`, `storage`.

## Localization

- English is the source language; German is a full translation. String catalogs: `App/Resources/Localizable.xcstrings`, `AppShortcuts.xcstrings`, `ServicesMenu.xcstrings`, `InfoPlist.xcstrings` and `Packages/SmallarizoKit/Sources/DropKit/Resources/Localizable.xcstrings`.
- `LocalizationTests` fails if a German translation is missing; `Scripts/check-localization.py` checks that every text used in code is in a catalog.
- The app language can be chosen in Settings → General (stored as the app’s own `AppleLanguages`); numbers and the output suffix (“-small”/“-klein”) follow it.

## Adding a format or a goal

- **Format:** add a case to `ImageKind` (UTType, extension), define the routing in `EngineRouter.plan`, implement the engine (`CompressionEngine`) and register it with the `EngineRouter` in `AppState`/`Intents`, extend detection in `FileIntake` and `FilePanels.supportedTypes`, add a golden fixture in `GoldenOutputTests` and re-record the reference on purpose.
- **Goal:** add a case to `Goal` (target size, edge limit, SSIM threshold), texts/symbol in `Goal+UI.swift`, a routing rule if needed, the tile in `DropStateView` and the Shortcuts entry in `PresetEntity` (its name is kept so existing shortcuts keep working).

## Quality assurance

- `swift test` in the package (including the golden test: images byte-identical, PDFs ±1 % because of date/ID) and `xcodebuild test` (app: state machine, every control, services, screenshots, localization, licenses).
- `OriginalsUntouchedTests` checks that originals are byte-identical and in place after all flows.
- Memory test: `SMALLARIZO_MEMORY_TEST=1 swift test -c release --filter MemoryBudgetTests`.
- Formatting: `xcrun swift-format format -i -r --configuration .swift-format App AppTests Packages/SmallarizoKit/Sources Packages/SmallarizoKit/Tests`.
