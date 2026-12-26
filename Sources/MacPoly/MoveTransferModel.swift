import Foundation
import Observation
import PolyCore
import PolyEvaluation
import PolyExchange

/// What the panel "Bring a Move" knows: a move, the figure that gets it, and what comes out. Nothing changes in the project until it is brought.
@MainActor @Observable
final class MoveTransferModel {
    enum Source: Hashable { case clip(SkeletonID, ClipID), file(ClipID), video }
    struct Result: Sendable {
        var made: BroughtMove
        let source: SkeletonMotion, target: SkeletonMotion
        /// How large the source stands in the project, compared with its bones.
        let sourceSize: Double
        let revision: UInt64
    }

    let editor: DocumentEditorState
    private(set) var file: MotionFile?
    private(set) var video: VideoTake?
    /// The part of the video that becomes the move, in seconds.
    var trim = 0.0...0.0 { didSet { if trim != oldValue, source == .video { refresh() } } }
    /// The shortest part that still holds a move.
    static let shortest = 0.3
    /// What is seen while a video is looked through.
    struct Watching { let name: String; var share = 0.0; var preview: VideoTake.Preview?; var body: SeenBody? }
    private(set) var watching: Watching?
    var source: Source? { didSet { if source != oldValue { corrections = [:]; typedName = nil; result = nil; refresh() } } }
    var target: SkeletonID? { didSet { if target != oldValue { corrections = [:]; typedName = nil; result = nil; refresh() } } }
    var settings = MotionTransferSettings() { didSet { if settings != oldValue { refresh() } } }
    private(set) var corrections = [JointID: JointID?]()
    /// The name the person typed. Otherwise the clip is named after the figure and the move.
    var typedName: String?
    private(set) var result: Result?
    private(set) var problem: String? { didSet { detail = nil } }
    /// The technical side of the problem.
    private(set) var detail: String?
    var isBusy: Bool { isReading || isWorking }
    private var isReading = false
    private var isWorking = false
    /// The move is ready and shown, and every frame of it is being looked at. On a detailed body that takes far longer.
    private(set) var isChecking = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var checking: Task<Void, Never>?
    /// Reading a file goes on while other choices are made.
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(_ editor: DocumentEditorState, target: SkeletonID? = nil) {
        self.editor = editor
        self.target = target ?? editor.rig.likelySkeleton(editor)
        source = moves.first { $0.rig.id != self.target }.flatMap { move in move.clips.first.map { .clip(move.rig.id, $0.id) } }
    }

    private var scene: DocumentSnapshot { editor.committedSnapshot }
    var figures: [SkeletonResource] { scene.skeletons.values.filter { !$0.joints.isEmpty }.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) } }
    var moves: [(rig: SkeletonResource, clips: [AnimationClip])] { figures.map { ($0, MotionCheck.clips(of: $0, in: scene)) }.filter { !$0.clips.isEmpty } }
    var targetRig: SkeletonResource? { target.flatMap { scene.skeletons[$0] } }
    var sourceRig: SkeletonResource? {
        switch source {
        case .clip(let rig, _): scene.skeletons[rig]
        case .file: file.flatMap { $0.scene.skeletons[$0.skeletonID] }
        case .video: result?.source.skeleton
        case nil: nil
        }
    }
    var match: BoneMatch? {
        guard let sourceRig, let targetRig else { return nil }
        var match = BoneMatch(from: sourceRig, to: targetRig)
        for (bone, other) in corrections { match.set(other, for: bone) }
        return match
    }
    var isCorrected: Bool { !corrections.isEmpty }
    var sourceName: String {
        switch source {
        case .clip(_, let clip): scene.clips[clip]?.name ?? ""
        case .file(let clip): file?.clips.first { $0.id == clip }?.name ?? ""
        case .video: video?.name ?? ""
        case nil: ""
        }
    }
    /// "Friend Walk", or "Friend Walk 2" when that is taken.
    var name: String {
        if let typedName { return typedName }
        guard let targetRig else { return "" }
        let base = scene.transferredName(sourceName, from: sourceRig, to: targetRig), taken = Set(scene.clips.values.map { $0.name.lowercased() })
        var name = base, number = 2
        while taken.contains(name.lowercased()) { name = "\(base) \(number)"; number += 1 }
        return name
    }

    /// Somebody without a figure gets one here.
    func addCharacter() {
        let before = Set(scene.skeletons.keys)
        editor.addCharacter(.hero)
        target = scene.skeletons.keys.first { !before.contains($0) } ?? target
    }

    func correct(_ bone: JointID, _ other: JointID?) { corrections[bone] = .some(other); refresh() }
    func forgetCorrections() { corrections = [:]; refresh() }

    static func canRead(_ url: URL) -> Bool { (MotionFile.formats + VideoFile.formats).contains(url.pathExtension.lowercased()) }

    func read(_ url: URL) {
        if VideoFile.formats.contains(url.pathExtension.lowercased()) { watch(url); return }
        reading?.cancel()
        watching = nil
        isReading = true
        problem = nil
        reading = Task {
            do {
                let found = try await Task.detached(priority: .userInitiated) { try MotionFile.read(url) }.value
                guard !Task.isCancelled else { return }
                isReading = false
                file = found
                // Also when the same file is read again.
                source = nil
                source = found.clips.first.map { .file($0.id) }
            } catch {
                guard !Task.isCancelled else { return }
                let words = MotionFile.words(for: error)
                isReading = false
                problem = words.title
                detail = words.detail
            }
        }
    }

    /// Finds the person in a video, picture by picture. The pictures are shown while they are looked at.
    private func watch(_ url: URL) {
        reading?.cancel()
        isReading = true
        problem = nil
        watching = Watching(name: url.deletingPathExtension().lastPathComponent)
        let turn = UUID()
        watchTurn = turn
        reading = Task {
            let work = Task.detached(priority: .userInitiated) { [weak self] in
                try await VideoFile.read(url, previews: true, progress: { share, preview, body in
                    guard let preview else { return }
                    Task { @MainActor in
                        guard let self, self.watchTurn == turn, self.watching != nil else { return }
                        self.watching?.share = share
                        self.watching?.preview = preview
                        self.watching?.body = body
                    }
                }, cancelled: { Task.isCancelled })
            }
            do {
                let found = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                isReading = false
                watching = nil
                source = nil
                video = found
                trim = found.best
                source = .video
            } catch {
                guard !Task.isCancelled else { return }
                let words = VideoFile.words(for: error)
                isReading = false
                watching = nil
                problem = words.title
                detail = words.detail
            }
        }
    }
    @ObservationIgnored private var watchTurn: UUID?

    /// Leaves the video. The move that was chosen before stays.
    func stopWatching() {
        reading?.cancel()
        isReading = false
        watching = nil
    }

    /// Works the move out again a moment after the last change.
    func refresh() {
        task?.cancel()
        checking?.cancel()
        isChecking = false
        problem = nil
        guard let source, let target else { result = nil; isWorking = false; return }
        if case .clip(target, _) = source {
            result = nil
            isWorking = false
            problem = "This move is already on this figure. Choose another figure."
            return
        }
        let scene = scene, file = file, video = video, trim = trim, corrections = corrections
        var selected = self.settings
        if source != .video { selected.footLock = .automatic }
        let settings = selected
        isWorking = true
        task = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) { () throws -> Result in
                let motion: SkeletonMotion
                switch source {
                case .clip(let rig, let id):
                    guard let clip = scene.clips[id] else { throw PolyCoreError.invalidOperation("This clip is gone. Choose another one.") }
                    motion = try SkeletonMotion(clip, of: rig, in: scene, cancelled: { Task.isCancelled })
                case .file(let id):
                    guard let file else { throw PolyCoreError.invalidOperation("Choose a motion file.") }
                    motion = try file.motion(id, cancelled: { Task.isCancelled })
                case .video:
                    guard let video else { throw PolyCoreError.invalidOperation("Choose a video.") }
                    motion = try video.motion(trim, cancelled: { Task.isCancelled })
                }
                // Only a look, so the name has to clash with nothing.
                let made = try scene.bringMove(motion, to: target, corrections: corrections, settings: settings, name: UUID().uuidString, checks: false, cancelled: { Task.isCancelled })
                let after = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
                guard let clip = after.clips[made.clip.clipID] else { throw PolyCoreError.invalidOperation("The motion could not be written.") }
                return Result(made: made, source: motion, target: try SkeletonMotion(clip, of: target, in: after, cancelled: { Task.isCancelled }),
                              sourceSize: file == nil || motion.skeleton.id != file?.skeletonID ? scene.rigPlace(of: motion.skeleton).map { cbrt(abs($0.determinant)) } ?? 1 : 1, revision: scene.revision)
            }
            do {
                let found = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                result = found
                isWorking = false
                check(found, in: scene)
            } catch {
                guard !Task.isCancelled else { return }
                result = nil
                isWorking = false
                problem = error.localizedDescription
            }
        }
    }

    /// Looks at every frame while the preview already plays and settings can change.
    private func check(_ shown: Result, in scene: DocumentSnapshot) {
        let before = checking
        isChecking = true
        checking = Task {
            // One look at a time, so quick changes don't pile up.
            await before?.value
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .utility) { try shown.made.checked(in: scene, cancelled: { Task.isCancelled }) }
            let made = try? await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            if let made { result?.made = made }
            isChecking = false
        }
    }

    func stop() {
        task?.cancel()
        checking?.cancel()
        reading?.cancel()
    }

    var refusal: String? {
        if editor.hasActivePreview { return "Apply or cancel the active preview first." }
        if scene.isReadOnly { return "This project can only be read." }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the new clip a name." }
        if result == nil { return problem ?? "Choose a move and a figure." }
        return isBusy ? "Working the move out" : nil
    }

    /// Writes the clip in one undo step and shows it.
    func bring() -> Bool {
        guard refusal == nil, let result, let target else { return false }
        guard result.revision == scene.revision else { problem = "The project changed. The move is worked out again."; refresh(); return false }
        do {
            let made = try scene.transferCommand(result.made.clip.motion, to: target, name: name)
            guard editor.commit(made.command) else { problem = editor.statusBannerMessage ?? "The move could not be added."; return false }
        } catch { problem = error.localizedDescription; return false }
        if !editor.isPlaying { editor.startPlayback() }
        return true
    }
}
