import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyExchange

// MARK: - One way in for every format

/// The menu, a dropped file, command search and anything else that opens files for the current scene all start here.
/// With no file the user chooses some.
extension DocumentEditorState {
    func beginImport(_ files: [URL] = []) { presentImport?(.importScene, files) }
    func beginImportGLB(from file: URL? = nil) { presentImport?(.importGLB, file.map { [$0] } ?? []) }
    func beginImportOBJ(from file: URL? = nil) { presentImport?(.importOBJ, file.map { [$0] } ?? []) }
    func beginImportFBX(from file: URL? = nil) { presentImport?(.importFBX, file.map { [$0] } ?? []) }
    func beginImportUSD(from file: URL? = nil) { presentImport?(.importUSD, file.map { [$0] } ?? []) }

    /// Adds finished imports in one undo step, or opens them in their own window when there is no plan.
    /// Returns false when the scene refused them, which the scene explains itself.
    func finishImport(_ results: [ExchangeImportResult], plan: SceneImportPlan.Outcome?, scene: DocumentSnapshot?, requested: HistoryRequest, files: [URL], dismiss: () -> Void) throws -> Bool {
        let target: DocumentEditorState
        if let plan {
            guard history.accepts(requested), !hasActivePreview else {
                throw ExchangeError.invalidInput("Your scene changed in the meantime. Look it over and import again.")
            }
            guard commit(plan.command) else { return false }
            target = self
            dismiss()
            var chosen = SelectionState()
            chosen.selectedObjectIDs = plan.replacements.flatMap(\.matched) + plan.objects.filter { id in snapshot.objects[id]?.parentID == nil }
            chosen.activeObjectID = chosen.selectedObjectIDs.first
            setSelectionDirectly(chosen)
        } else {
            guard let scene, let controller = NSDocumentController.shared as? MacPolyDocumentController else {
                throw ExchangeError.invalidInput("Cannot open a separate window.")
            }
            let document = MacPolyDocument(imported: scene.asNewScene(imported: true))
            target = document.editorState
            dismiss()
            controller.addDocument(document)
            controller.presentDocument(document, forceNewWindow: true)
        }
        let names = files.count == 1 ? files[0].lastPathComponent : "\(files.count) files"
        let changes = results.reduce(0) { $0 + $1.report.warnings.count }
        let onlyReplaces = plan.map { $0.replacements.count == results.count } ?? false
        target.statusBannerMessage = results.contains(where: \.isPartialPreview) ? "Opened \(names) to look at. It cannot be changed." : (onlyReplaces ? "Replaced \(names)." : "Imported \(names).")
            + (changes == 0 ? "" : changes == 1 ? " " + (results.lazy.compactMap(\.report.warnings.first).first?.message ?? "") : " \(changes) things changed or were left out.")
        // Whoever replaces a file is looking at it already.
        if !onlyReplaces { target.frameVisibleScene() }
        // Whoever brings in a character wants to see it move.
        if let clip = plan == nil ? target.activeClip : plan?.clip.flatMap({ target.snapshot.clips[$0] }), !clip.tracks.isEmpty || !target.snapshot.meshCaches.isEmpty {
            target.showTimeline = true
            target.currentFrame = clip.startFrame
            target.startPlayback()
        }
        return true
    }
}

// MARK: - Session

/// The files of one import window and what is in them.
@MainActor
@Observable
final class SceneImportSession {
    struct Item: Identifiable {
        enum State {
            case reading
            case ready(ExchangeImportResult, SceneImportSummary)
            case failed(String)
        }

        let url: URL
        var state = State.reading
        /// The versions that were chosen, by `SceneVariant.id`.
        var variants = [String: String]()
        var id: URL { url }

        var result: ExchangeImportResult? { if case .ready(let result, _) = state { result } else { nil } }
        var summary: SceneImportSummary? { if case .ready(_, let summary) = state { summary } else { nil } }
        /// What this file would change if it took the place of its earlier import. Nil when the scene has none.
        var earlier: ImportReplacement?
        var replaces = false
        /// Nobody loses work without being asked, so this starts open.
        var choice = SceneImportReplace()
        var isUndecided: Bool { replaces && earlier?.edited.isEmpty == false && choice.edited == .ask }
        var isReading: Bool { if case .reading = state { true } else { false } }
        /// The file is shown already, and an earlier import of it is being looked for.
        var isComparing = false
        /// Goes on for a while, so the window says what it is doing.
        var takesLong = false
        var failure: String? { if case .failed(let text) = state { text } else { nil } }
    }

    private static let key = "macpoly.import.settings"

    private(set) var items = [Item]()
    var shown: URL?
    private(set) var folder: URL?
    private(set) var settings: SceneImportSettings
    let pictures = SceneImportPictures()
    @ObservationIgnored private var readers = [URL: Task<Void, Never>]()
    /// Files are large, so each waits for the one before it.
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private let store: UserDefaults
    /// Nothing is read before the window is there, or after it has gone.
    @ObservationIgnored private(set) var isRunning = false
    #if DEBUG
    /// Makes every file take at least this long, so that pictures and tests can act while one is being read.
    @ObservationIgnored var slowsReading: Duration?
    /// How often a file was being read when the window went away.
    @ObservationIgnored private(set) var interruptions = 0
    #endif

    private let projectRate: Int?
    private let scene: DocumentSnapshot?

    init(_ files: [URL], projectRate: Int? = nil, scene: DocumentSnapshot? = nil, store: UserDefaults = StudioSectionStore.defaults) {
        self.store = store
        self.projectRate = projectRate
        self.scene = scene
        settings = store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SceneImportSettings.self, from: $0) } ?? .init()
        add(files)
    }

    var current: Item? { items.first { $0.id == shown } ?? items.first }
    var results: [ExchangeImportResult] { items.compactMap(\.result) }
    var isReading: Bool { items.contains { $0.isReading || $0.isComparing } }
    func has(_ extensions: String...) -> Bool { items.contains { extensions.contains($0.url.pathExtension.lowercased()) } }

    func add(_ files: [URL]) {
        let fresh = files.map(\.standardizedFileURL).filter { file in !items.contains { $0.url == file } }
        for file in fresh {
            guard !items.contains(where: { $0.url == file }) else { continue }
            items.append(Item(url: file))
            read(file)
        }
        if shown == nil || !fresh.isEmpty { shown = fresh.first ?? items.first?.url }
    }

    func remove(_ file: URL) {
        readers.removeValue(forKey: file)?.cancel()
        items.removeAll { $0.url == file }
        pictures.forget(file)
        if shown == file { shown = items.first?.url }
    }

    /// Remembers a setting. Files are read again when it changes what they hold.
    func change(_ edit: (inout SceneImportSettings) -> Void) {
        var next = settings
        edit(&next)
        guard next != settings else { return }
        var same = next
        same.addsToScene = settings.addsToScene
        let needsReading = same != settings
        settings = next
        if let data = try? JSONEncoder().encode(next) { store.set(data, forKey: Self.key) }
        if needsReading { items.forEach { read($0.url) } }
    }

    func use(_ folder: URL?) {
        self.folder = folder
        items.forEach { read($0.url) }
    }

    func choose(_ option: String, for variant: SceneVariant, in file: URL) {
        guard let index = items.firstIndex(where: { $0.url == file }) else { return }
        items[index].variants[variant.id] = option
        read(file)
    }

    func setReplaces(_ value: Bool, in file: URL) {
        guard let index = items.firstIndex(where: { $0.url == file }) else { return }
        items[index].replaces = value && items[index].earlier != nil
    }

    func setChoice(_ choice: SceneImportReplace, in file: URL) {
        guard let index = items.firstIndex(where: { $0.url == file }) else { return }
        items[index].choice = choice
    }

    /// Reads what is still to be read, also after the window was away for a moment.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        for item in items {
            if item.isReading || item.isComparing { read(item.url) } else if let result = item.result, pictures.strips[item.url]?.isComplete != true { pictures.draw(result.snapshot, for: item.url) }
        }
    }

    func stop() {
        #if DEBUG
        if isRunning, items.contains(where: \.isReading) { interruptions += 1 }
        #endif
        isRunning = false
        readers.values.forEach { $0.cancel() }
        readers = [:]
        pictures.stop()
    }

    private func read(_ file: URL) {
        guard let index = items.firstIndex(where: { $0.url == file }) else { return }
        readers[file]?.cancel()
        items[index].state = .reading
        items[index].earlier = nil
        items[index].isComparing = false
        items[index].takesLong = false
        pictures.forget(file)
        guard isRunning else { return }
        let settings = settings, folder = folder, variants = items[index].variants, rate = projectRate, before = last, scene = scene
        let task = Task { [weak self] in
            await before?.value
            guard !Task.isCancelled else { return }
            @MainActor func change(_ edit: (inout Item) -> Void) {
                guard !Task.isCancelled, let self, let index = self.items.firstIndex(where: { $0.url == file }) else { return }
                edit(&self.items[index])
            }
            let clock = Task { try await Task.sleep(for: .seconds(1.5)); change { $0.takesLong = true } }
            defer { clock.cancel() }
            #if DEBUG
            if let pause = self?.slowsReading { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            #endif
            let reader = Task.detached(priority: .userInitiated) {
                let result = try settings.read(file, folder: folder, variants: variants, projectRate: rate)
                try Task.checkCancellation()
                return (result, SceneImportSummary(result))
            }
            let result: ExchangeImportResult
            switch await withTaskCancellationHandler(operation: { await reader.result }, onCancel: { reader.cancel() }) {
            case .failure(let error): return change { $0.state = .failed(ExchangeError.plainText(error)) }
            case .success(let (read, summary)):
                result = read
                change { $0.state = .ready(read, summary); $0.isComparing = scene != nil }
            }
            guard !Task.isCancelled else { return }
            self?.pictures.draw(result.snapshot, for: file)
            guard let scene else { return }
            // A file that cannot be compared can still be added.
            let comparer = Task.detached(priority: .userInitiated) { try? result.replacement(in: scene) }
            let earlier = await withTaskCancellationHandler(operation: { await comparer.value }, onCancel: { comparer.cancel() })
            change {
                $0.earlier = earlier
                // The very same file, changed since, is almost always meant to take its old place.
                $0.replaces = earlier.map { $0.isSameFile && $0.changesAnything } ?? false
                $0.isComparing = false
            }
        }
        readers[file] = task
        last = task
    }
}
