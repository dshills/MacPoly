import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Shows where selected objects or bones travel, and nearby poses as ghosts. Only the canvas draws them.
@MainActor @Observable
final class MotionTrailTool {
    var isOn = false
    /// Zero shows the whole clip.
    var framesAround = 0
    var ghostsPerSide = 0
    var ghostStep = 4
    private(set) var note: String?

    private struct Key: Equatable { let revision: UInt64; let request: MotionTrails.Request }
    @ObservationIgnored private var shown: (key: Key, trails: MotionTrails)?
    @ObservationIgnored private var failed: Key?
    @ObservationIgnored private var sampling: (key: Key, task: Task<Void, Never>, work: Task<MotionTrails, any Error>)?

    func stop() {
        sampling?.work.cancel()
        sampling?.task.cancel()
        sampling = nil
        shown = nil
        failed = nil
    }

    private func request(_ editor: DocumentEditorState) -> MotionTrails.Request? {
        guard let clip = editor.activeClip else { return nil }
        let subjects: [MotionTrails.Subject]
        if editor.rig.isPosing(editor), let id = editor.rig.skeletonID { subjects = editor.rig.bones.sorted().map { .bone(id, $0) } }
        else { subjects = editor.selection.selectedObjectIDs.filter { editor.committedSnapshot.objects[$0] != nil }.map { .object($0) } }
        guard !subjects.isEmpty else { return nil }
        let now = editor.currentFrame
        let range = framesAround > 0 ? (now - framesAround)...(now + framesAround) : min(clip.startFrame, clip.endFrame)...max(clip.startFrame, clip.endFrame)
        let ghosts = ghostsPerSide > 0 && !editor.isPlaying
            ? (1...min(ghostsPerSide, MotionTrails.maximumGhosts / 2)).flatMap { [now - $0 * ghostStep, now + $0 * ghostStep] } : []
        return .init(subjects: Array(subjects.prefix(MotionTrails.maximumSubjects)), clipID: clip.id, range: range, ghosts: ghosts)
    }

    func add(to sketch: inout SketchOverlayState?, editor: DocumentEditorState) {
        guard isOn, editor.workspace != .render else { if shown != nil || sampling != nil { stop() }; return }
        guard let request = request(editor) else {
            stop()
            say(editor.activeClip == nil ? "Add keys first. A trail needs motion." : "Select an object or a bone to see its path.")
            return
        }
        refresh(Key(revision: editor.committedSnapshot.revision, request: request), editor)
        guard let trails = shown?.trails, shown?.key.request.subjects == request.subjects, shown?.key.request.clipID == request.clipID else { return }
        var result = sketch ?? SketchOverlayState()
        result.isOnTop = true
        let now = editor.currentFrame, size: Float = trails.paths.count > 8 ? 3 : 4
        for path in trails.paths where path.points.count > 1 {
            var past = [SIMD3<Double>](), next = [SIMD3<Double>]()
            for i in 1..<path.points.count {
                if path.frames[i] <= now { past += [path.points[i - 1], path.points[i]] } else { next += [path.points[i - 1], path.points[i]] }
            }
            result.lines.append(.init(past, color: SIMD4(1, 0.45, 0.35, 1)))
            result.lines.append(.init(next, color: SIMD4(0.35, 0.85, 0.5, 1)))
            result.points.append(.init(path.points, color: SIMD4(0.9, 0.9, 0.95, 0.9), size: size))
            result.points.append(.init(path.keys.map(\.point), color: SIMD4(1, 0.8, 0.1, 1), size: 9))
            if let i = path.frames.firstIndex(of: now) { result.points.append(.init([path.points[i]], color: SIMD4(1, 1, 1, 1), size: 11)) }
        }
        for ghost in trails.ghosts {
            let far = min(1, Float(abs(ghost.frame - now)) / Float(max(1, ghostStep * max(1, ghostsPerSide)))), alpha = 0.75 - far * 0.45
            result.lines.append(.init(ghost.lines, color: ghost.frame < now ? SIMD4(1, 0.45, 0.35, alpha) : SIMD4(0.35, 0.85, 0.5, alpha)))
        }
        sketch = result
    }

    /// Drawing must not change what the interface observes, so notes follow a moment later.
    private func say(_ text: String?) {
        guard note != text else { return }
        Task { @MainActor [weak self] in if self?.note != text { self?.note = text } }
    }

    private func refresh(_ key: Key, _ editor: DocumentEditorState) {
        guard shown?.key != key, sampling?.key != key, failed != key else { return }
        sampling?.work.cancel()
        sampling?.task.cancel()
        let document = editor.committedSnapshot
        let work = Task.detached(priority: .utility) { try MotionTrails.sample(document, key.request) }
        let task = Task { [weak self, weak editor] in
            let result = await work.result
            guard let self, self.sampling?.key == key else { return }
            self.sampling = nil
            switch result {
            case .success(let trails):
                self.shown = (key, trails)
                self.say(trails.stride > 1 ? "A long range. Every \(trails.stride) frames are shown." : nil)
            case .failure(let error):
                guard !(error is CancellationError) else { return }
                self.failed = key
                self.shown = nil
                self.say(error.localizedDescription)
            }
            editor?.onRequestViewportRedraw?()
        }
        sampling = (key, task, work)
    }
}
