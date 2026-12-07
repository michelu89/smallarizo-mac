import AppKit
import CoreEngine
import DropKit
import ImageEngine
import Observation
import PDFEngine
import PDFKit
import Storage
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class AppState {
    var items: [FileItem] = []
    private(set) var skippedCount = 0
    private(set) var skippedNames: [String] = []
    var formatUndo: [URL: FileItem] = [:]
    var dragConversionHint: LocalizedStringResource?
    var rejectsDrag = false
    private(set) var dropCount = 0
    private(set) var batchNumber = 0
    private(set) var panel = PanelMachine()
    private(set) var dropHover = DropHover()
    var hoveredGoal: Goal? { dropHover.current }
    var phase: PanelPhase { panel.phase }
    private(set) var shownPhase: PanelPhase = .dropZone
    @ObservationIgnored private var leavingItems: Set<UUID> = []
    var swappedItems: Set<UUID> = []
    var pastedSources: Set<URL> = []
    var isPanelPresented: Bool { panel.phase.isVisible }
    private(set) var pendingURLs: [URL] = []
    private(set) var batchGoal: Goal?
    private(set) var batchTarget: Int?
    private(set) var sessionBatchCount = 0
    @ObservationIgnored var followUp: FollowUp?
    @ObservationIgnored var pendingFollowUp: FollowUp?
    var mailOffer: Bool { panel.phase == .mailOffer }
    @ObservationIgnored let resultStore = ResultStore()
    @ObservationIgnored lazy var sharingDelegate = SharingDelegate { [weak self] in
        Log.sharing.info("share service chosen")
        self?.send(.shareCompleted)
    }
    @ObservationIgnored let mailComposer = MailComposer()
    @ObservationIgnored var closeMenuWindow: (() -> Void)?
    @ObservationIgnored weak var screenshotWatcher: ScreenshotWatcher?
    @ObservationIgnored private var screenshotOnly: Bool?
    @ObservationIgnored private var activeBatches = 0
    @ObservationIgnored private var waitingScreenshots: [URL] = []
    @ObservationIgnored private var pendingDeletions: Set<URL> = []
    @ObservationIgnored private var reservedSources: Set<URL> = []
    @ObservationIgnored var betterQualityTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var mergeTask: Task<Void, Never>?
    @ObservationIgnored var removalDelay: Duration = .seconds(60)
    #if DEBUG
    @ObservationIgnored var openPanelOverride: (() -> [URL]?)?
    @ObservationIgnored var mailOverride: ((MailRoute, [URL]) -> MailOutcome)?
    #endif
    @ObservationIgnored weak var shareAnchor: NSView?
    var notice: LocalizedStringResource?
    var history: [HistoryEntry] = []
    var mergeOrder: [UUID] = []
    var mergeFitsSize = false
    var isMerging = false
    var mergeInfos: [URL: MergeInfo] = [:]
    @ObservationIgnored var sessionPasswords: [URL: String] = [:]

    let settings: AppSettings
    let saveOptions: SaveOptions

    @ObservationIgnored weak var panelController: PanelController?
    @ObservationIgnored let scheduler: JobScheduler
    @ObservationIgnored var batchTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let loupeWindows = LoupeWindowController()
    @ObservationIgnored private let thumbnailSlots = AsyncLimiter(limit: 3)
    @ObservationIgnored let historyStore: HistoryStore
    @ObservationIgnored var saveChain: Task<Void, Never>?
    @ObservationIgnored var historyChain: Task<Void, Never>?

    nonisolated static let sharedScheduler = JobScheduler(
        router: EngineRouter(engines: [ImageEngine(), PDFEngine(), SVGEngine()]), store: ResultStore())

    static var inboxRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Inbox", isDirectory: true)
    }

    static var legacyInboxRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Incoming", isDirectory: true)
    }

    static func newInboxFolder() -> URL {
        inboxRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    static func isTemporaryOriginal(_ url: URL) -> Bool {
        url.resolvingSymlinksInPath().path.hasPrefix(inboxRoot.resolvingSymlinksInPath().path + "/")
    }

    static func inboxFolder(of url: URL) -> URL? {
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard folder.deletingLastPathComponent().path == inboxRoot.resolvingSymlinksInPath().path else { return nil }
        return folder
    }

    init(
        settings: AppSettings = AppSettings(),
        saveOptions: SaveOptions = SaveOptions(),
        historyStore: HistoryStore = HistoryStore(),
        scheduler: JobScheduler = AppState.sharedScheduler
    ) {
        self.scheduler = scheduler
        self.settings = settings
        self.saveOptions = saveOptions
        self.historyStore = historyStore
    }

    var autoShowPanel: Bool {
        get { settings.autoShowPanel }
        set {
            settings.autoShowPanel = newValue
            panelController?.setMonitoring(enabled: newValue)
        }
    }

    var panelPosition: PanelPosition {
        get { settings.panelPosition }
        set {
            settings.panelPosition = newValue
            panelController?.layoutChanged()
        }
    }

    var screenMode: PanelScreenMode {
        get { settings.screenMode }
        set {
            settings.screenMode = newValue
            panelController?.screenModeChanged()
        }
    }

    var showsEdgeHandle: Bool {
        get { settings.showsEdgeHandle }
        set {
            settings.showsEdgeHandle = newValue
            panelController?.layoutChanged()
        }
    }

    func send(_ event: PanelEvent) {
        let wasVisible = panel.phase.isVisible
        var preview = panel
        if !wasVisible && preview.handle(event).isVisible { panelController?.prepareForShow() }
        withAnimation(Self.transition) {
            let next = panel.handle(event)
            if next != .hidden { shownPhase = next }
            if event == .dropped || event == .dragEndedWithoutDrop || event == .goalChosen { dropHover.reset() }
        }
        panelController?.sync(visible: panel.phase.isVisible, wasVisible: wasVisible)
        if !pendingURLs.isEmpty, panel.phase != .choosingGoal, panel.beforeDrag != .choosingGoal { discardPendingURLs() }
        flushWaitingScreenshots()
    }

    static let transition: Animation = Design.Motion.standard

    func dropHoverChanged(_ goal: Goal, entered: Bool) {
        if entered {
            withAnimation(Design.Motion.quick) { _ = dropHover.enter(goal) }
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: DropHover.exitDelay)
            guard let self else { return }
            withAnimation(Design.Motion.quick) { _ = self.dropHover.clearIfStill(goal) }
        }
    }

    var isProcessing: Bool { items.contains { !$0.state.isTerminal } }
    var results: [JobResult] { items.compactMap(\.result) }
    var resultURLs: [URL] { results.map(\.outputURL) }
    var finishedCount: Int { items.count { $0.state.isTerminal } }
    var totalOriginalBytes: Int { results.reduce(0) { $0 + $1.originalBytes } }
    var totalOutputBytes: Int { results.reduce(0) { $0 + $1.outputBytes } }
    var savedFraction: Double {
        guard totalOriginalBytes > 0 else { return 0 }
        return max(0, 1 - Double(totalOutputBytes) / Double(totalOriginalBytes))
    }

    func dropAccepted() {
        dropCount += 1
        panelController?.dropReceived()
    }

    func receiveDrop(_ urls: [URL], goal: Goal) {
        dragFinished()
        dropAccepted()
        Log.jobs.info("drop: \(urls.count) items, goal \(goal.rawValue, privacy: .public)")
        send(.dropped)
        start(urls, goal: goal)
    }

    func start(_ urls: [URL], goal: Goal, fromScreenshots: Bool = false) {
        dropLeavingItems()
        notice = nil
        discardPendingURLs()
        if items.isEmpty {
            skippedCount = 0
            skippedNames = []
            batchNumber += 1
            sessionBatchCount = 0
        }
        if let pending = pendingFollowUp {
            followUp = pending
            pendingFollowUp = nil
        }
        saveOptions.beginBatch()
        launch(
            urls, goal: goal, batch: BatchTag(target: Self.target(for: goal, settings: settings)), countsAsBatch: true,
            fromScreenshots: fromScreenshots)
    }

    func launch(
        _ urls: [URL], goal: Goal, batch: BatchTag, countsAsBatch: Bool = false, fromScreenshots: Bool = false
    ) {
        track(fromScreenshots: fromScreenshots) { state in
            await state.process(urls, goal: goal, batch: batch, countsAsBatch: countsAsBatch)
        }
    }

    func track(fromScreenshots: Bool = false, _ work: @escaping @MainActor (AppState) async -> Void) {
        screenshotOnly = (screenshotOnly ?? true) && fromScreenshots
        activeBatches += 1
        let taskID = UUID()
        batchTasks[taskID] = Task { [weak self] in
            if let self { await work(self) }
            guard let self else { return }
            self.batchTasks[taskID] = nil
            self.activeBatches -= 1
            self.finishBatchIfIdle()
            if !Task.isCancelled { self.runFollowUp() }
        }
    }

    func cancel() {
        for task in batchTasks.values { task.cancel() }
        for task in betterQualityTasks.values { task.cancel() }
        betterQualityTasks = [:]
        mergeTask?.cancel()
        mergeTask = nil
        isMerging = false
        followUp = nil
        pendingFollowUp = nil
    }

    func clear() {
        let shown = !items.isEmpty || [.choosingGoal, .mergeSetup].contains(panel.phase)
        cancel()
        let sources = Array(Set(items.map(\.sourceURL)).union(formatUndo.keys))
        items = []
        leavingItems = []
        resetSession()
        releaseInboxCopies(sources)
        if shown { send(.allItemsRemoved) }
    }

    func deleteAllResults() async -> Int {
        clear()
        let results = ResultStore.defaultRoot
        let inbox = Self.inboxRoot
        let removed = await Background.run {
            Cleanup.removeAllResults(in: inbox)
            return Cleanup.removeAllResults(in: results)
        }
        reloadHistory()
        return removed
    }

    private func resetSession() {
        skippedCount = 0
        skippedNames = []
        sessionBatchCount = 0
        notice = nil
        sessionPasswords = [:]
        mergeInfos = [:]
        mergeOrder = []
        pastedSources = []
        swappedItems = []
        formatUndo = [:]
    }

    func releaseInboxCopies(_ urls: some Sequence<URL>) {
        let shown = items.filter { !leavingItems.contains($0.id) }.map(\.sourceURL)
        let inUse = Set(shown).union(pendingURLs).union(formatUndo.keys).union(waitingScreenshots).union(reservedSources)
        let busyFolders = Set(inUse.compactMap(Self.inboxFolder))
        var folders: Set<URL> = []
        for url in urls where !inUse.contains(url) {
            pastedSources.remove(url)
            mergeInfos[url] = nil
            sessionPasswords[url] = nil
            if let folder = Self.inboxFolder(of: url), !busyFolders.contains(folder) { folders.insert(folder) }
        }
        Self.removeFolders(folders)
    }

    static func removeFolders(_ folders: Set<URL>) {
        guard !folders.isEmpty else { return }
        Task.detached(priority: .utility) {
            for folder in folders { try? FileManager.default.removeItem(at: folder) }
        }
    }

    private func discardPendingURLs() {
        guard !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs = []
        releaseInboxCopies(urls)
    }

    private func presentOpenPanel(completion: @escaping @MainActor ([URL]) -> Void) {
        #if DEBUG
        if let override = openPanelOverride {
            if let urls = override() { completion(urls) }
            return
        }
        #endif
        FilePanels.chooseFiles(completion: completion)
    }

    func chooseFiles(for goal: Goal) {
        presentOpenPanel { [weak self] urls in
            self?.send(.goalChosen)
            self?.start(urls, goal: goal)
        }
    }

    static func target(for goal: Goal, settings: AppSettings) -> Int? {
        goal == .customSize ? settings.targetBytes : goal.targetBytes
    }

    var resultDescription: ResultDescription? {
        ResultDescription.describe(results, target: sessionBatchCount == 1 ? batchTarget : nil)
    }

    var lastGoal: Goal { batchGoal ?? .auto }

    func chooseFilesThenGoal() {
        presentOpenPanel { [weak self] urls in self?.askForGoal(urls) }
    }

    func askForGoal(_ urls: [URL]) {
        let replaced = pendingURLs.filter { !urls.contains($0) }
        pendingURLs = urls
        releaseInboxCopies(replaced)
        send(.filesChosen)
    }

    func receiveExternal(_ urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }
        askForGoal(fileURLs)
    }

    func handleScreenshots(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if holdsScreenshots {
            Log.jobs.info("screenshots wait: \(urls.count)")
            waitingScreenshots += urls
            return
        }
        Log.jobs.info("screenshots: \(urls.count)")
        send(.dropped)
        start(urls, goal: .auto, fromScreenshots: true)
    }

    private var holdsScreenshots: Bool {
        let busy: [PanelPhase] = [.choosingGoal, .mergeSetup]
        return isMerging || busy.contains(panel.phase) || panel.beforeDrag.map(busy.contains) == true
    }

    private func flushWaitingScreenshots() {
        guard !waitingScreenshots.isEmpty, !holdsScreenshots else { return }
        let urls = waitingScreenshots
        waitingScreenshots = []
        Task { [weak self] in self?.handleScreenshots(urls) }
    }

    func choose(_ goal: Goal) {
        let urls = pendingURLs
        guard !urls.isEmpty else { return }
        pendingURLs = []
        send(.goalChosen)
        start(urls, goal: goal)
    }

    func cancelGoalChoice() {
        send(.goalCancelled)
        if phase == .results { panelController?.resultShown() }
    }

    #if DEBUG
    func showForPreview(_ previewItems: [FileItem], target: Int? = nil) {
        let batch = BatchTag(target: target)
        items = previewItems.map { item in
            var item = item
            item.batch = batch
            return item
        }
        batchTarget = target
    }
    #endif

    func remove(_ itemID: UUID) {
        guard let item = items.first(where: { $0.id == itemID }) else { return }
        discardFiles(of: item)
        forgetHistory([item.historyKey])
        betterQualityTasks.removeValue(forKey: itemID)?.cancel()
        swappedItems.remove(itemID)
        formatUndo[item.sourceURL] = nil
        withAnimation(Design.Motion.standard) {
            items.removeAll { $0.id == itemID }
        }
        releaseInboxCopies([item.sourceURL])
        Log.panel.info("removed one result, \(self.items.count) left")
        if items.isEmpty { send(.allItemsRemoved) }
    }

    func removeAll() {
        cancel()
        for item in items { discardFiles(of: item) }
        forgetHistory(items.map(\.historyKey))
        let sources = Array(Set(items.map(\.sourceURL)).union(formatUndo.keys))
        withAnimation(Design.Motion.standard) { items = [] }
        swappedItems = []
        formatUndo = [:]
        releaseInboxCopies(sources)
        send(.allItemsRemoved)
    }

    private func discardFiles(of item: FileItem) {
        let results = [item.result, formatUndo[item.sourceURL]?.result].compactMap { $0 }
        for result in results {
            deleteLater(result.outputURL)
            if let alternative = result.alternative { deleteLater(alternative.outputURL) }
        }
    }

    func deleteLater(_ url: URL) {
        pendingDeletions.insert(url)
        let delay = removalDelay
        Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard let self, self.pendingDeletions.remove(url) != nil else { return }
            let store = self.resultStore
            await Background.run { _ = store.remove(url) }
        }
    }

    var hasPendingDeletions: Bool { !pendingDeletions.isEmpty }

    func prepareForTermination() async {
        await saveChain?.value
        await historyChain?.value
        let due = pendingDeletions
        pendingDeletions = []
        let store = resultStore
        await Background.run {
            for url in due { store.remove(url) }
        }
    }

    var liveResultFolders: Set<URL> {
        let shown = items.compactMap(\.result) + formatUndo.values.compactMap(\.result)
        let outputs = shown.flatMap { [$0.outputURL] + ($0.alternative.map { [$0.outputURL] } ?? []) }
        return Set(outputs.map { $0.deletingLastPathComponent() })
    }

    func openPreview(for result: JobResult) {
        Log.sharing.info("preview opened")
        loupeWindows.showPreview(original: result.sourceURL, result: result.outputURL)
    }

    func openComparison(for result: JobResult? = nil) {
        guard let result = result ?? results.first(where: { $0.passThrough == nil }) ?? results.first else { return }
        if result.outputKind == .pdf {
            loupeWindows.showPDF(original: result.sourceURL, result: result.outputURL)
        } else {
            loupeWindows.show(original: result.sourceURL, result: result.outputURL)
        }
    }

    func hidePanel() {
        send(.closePressed)
    }

    func finishSession() {
        cancel()
        let finished = Set(items.map(\.id))
        let sources = Array(Set(items.map(\.sourceURL)).union(formatUndo.keys))
        resetSession()
        send(.closePressed)
        guard panelController != nil else {
            items = []
            releaseInboxCopies(sources)
            return
        }
        leavingItems.formUnion(finished)
        releaseInboxCopies(sources)
        Task { [weak self] in
            try? await Task.sleep(for: Self.slideOutDuration)
            self?.dropLeavingItems()
        }
    }

    static let slideOutDuration: Duration = .milliseconds(500)
    static let screenshotOfferDuration: Duration = .seconds(12)

    private func dropLeavingItems() {
        guard !leavingItems.isEmpty else { return }
        let leaving = leavingItems
        leavingItems = []
        items.removeAll { leaving.contains($0.id) }
    }

    private func process(_ urls: [URL], goal: Goal, batch: BatchTag, countsAsBatch: Bool) async {
        let intake = await Background.run {
            FileIntake().resolve(urls)
        }
        guard !Task.isCancelled else {
            releaseInboxCopies(urls)
            return
        }
        let active = Set(items.filter(\.isActiveOrFinished).map(\.sourceURL)).union(reservedSources)
        let newItems = intake.items.filter { !active.contains($0.url) }
        let reserved = Set(newItems.map(\.url))
        reservedSources.formUnion(reserved)
        skippedCount += intake.skippedUnsupported
        skippedNames += intake.skippedNames

        let batchBytes = newItems.reduce(0) { $0 + $1.byteCount }
        let hasRoom = await Background.run { DiskSpace.hasRoom(forBatchOf: batchBytes) }
        reservedSources.subtract(reserved)
        guard !Task.isCancelled else {
            releaseInboxCopies(urls)
            return
        }
        guard hasRoom else {
            notice = "Not enough free disk space for these files."
            releaseInboxCopies(urls)
            return
        }

        let jobs = Job.batch(
            from: newItems, goal: goal, customTargetBytes: settings.targetBytes, preference: settings.outputPreference)
        guard !jobs.isEmpty else {
            if intake.skippedUnsupported > 0 {
                notice = "Not supported: \(Self.nameList(intake.skippedNames))"
            }
            releaseInboxCopies(urls)
            return
        }
        Log.jobs.info("batch: \(jobs.count) jobs, goal \(goal.rawValue, privacy: .public)")
        if countsAsBatch {
            sessionBatchCount += 1
            batchGoal = goal
            batchTarget = batch.target
        }

        let sources = Set(jobs.map(\.sourceURL))
        items.removeAll { sources.contains($0.sourceURL) && !$0.isActiveOrFinished }
        items.insert(
            contentsOf: jobs.map {
                FileItem(id: $0.id, sourceURL: $0.sourceURL, goal: goal, state: .queued, batch: batch, job: $0, historyID: $0.id)
            }, at: 0)
        loadThumbnails(for: jobs)
        await runJobs(jobs, replacing: [:])
    }

    var sessionBatch: SessionBatch {
        get { SessionBatch(count: sessionBatchCount, goal: batchGoal, target: batchTarget) }
        set {
            sessionBatchCount = newValue.count
            batchGoal = newValue.goal
            batchTarget = newValue.target
        }
    }

    private func finishBatchIfIdle() {
        guard activeBatches == 0, !isProcessing else { return }
        send(.jobsFinished(hasItems: !items.isEmpty))
        if !items.isEmpty {
            panelController?.resultShown(timeout: screenshotOnly == true ? Self.screenshotOfferDuration : PanelController.idleTimeout)
        }
        screenshotOnly = nil
    }

    func apply(_ event: JobEvent) {
        switch event {
        case .downloading(let id):
            update(id) { $0.state = .downloading }
        case .started(let id):
            update(id) { $0.state = .running(progress: 0) }
        case .pages(let id, let current, let total):
            update(id) { $0.pages = (current, total) }
        case .progress(let id, let fraction):
            update(id) { item in
                if case .running(let shown) = item.state, fraction - shown >= 0.02 || fraction >= 1 {
                    item.state = .running(progress: fraction)
                }
            }
        case .finished(let result):
            withAnimation(Design.Motion.standard) {
                update(result.jobID) { $0.state = .finished(result) }
            }
        case .failed(let id, let error):
            update(id) { $0.state = .failed(error) }
        case .cancelled(let id):
            update(id) { $0.state = .cancelled }
        case .batchFinished:
            break
        }
    }

    func update(_ id: UUID, _ change: (inout FileItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    func loadThumbnails(for jobs: [Job]) {
        for job in jobs where job.isReadable {
            let id = job.id
            let url = job.sourceURL
            let kind = job.kind
            let slots = thumbnailSlots
            Task { [weak self] in
                let box = await slots.run {
                    await Background.run { Self.thumbnail(for: url, kind: kind) }
                }
                guard let image = box.image else { return }
                self?.update(id) { $0.thumbnail = image }
            }
        }
    }

    nonisolated private static func thumbnail(for url: URL, kind: ImageKind) -> ImageBox {
        switch kind {
        case .pdf:
            ImageBox(PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: NSSize(width: 160, height: 160), for: .mediaBox))
        case .svg:
            ImageBox((try? Data(contentsOf: url)).flatMap(SVGEngine.render).map { NSImage(cgImage: $0, size: .zero) })
        default:
            ImageBox(Thumbnailer.thumbnail(for: url, maxPixelSize: 160).map { NSImage($0) })
        }
    }
}
