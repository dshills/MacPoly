import Foundation
import Observation
import PolyCore
import PolyEvaluation

/// What the panel "Fewer Bones for a Game" knows: how many bones may stay, and what the figure looks like then. The project changes only when it is used.
@MainActor @Observable
final class FewerBonesModel {
    let editor: DocumentEditorState
    var target: SkeletonID? { didSet { if target != oldValue { start() } } }
    /// How many bones the whole figure may keep. All of them at first.
    var total = 0 { didSet { if total != oldValue { refresh() } } }
    private(set) var groups = [Group]()
    /// Bones that were clicked: they go, whatever it looks like.
    private(set) var marked = Set<JointID>()
    private(set) var result: ReducedBones?
    private(set) var problem: String?
    private(set) var isBusy = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision: UInt64 = 0

    struct Group: Identifiable {
        var id: String { family.name }
        let family: BoneFamily
        /// So many are needed by something or belong to the body.
        let needed: Int
        var keep: Int
    }

    init(_ editor: DocumentEditorState, target: SkeletonID? = nil) {
        self.editor = editor
        self.target = target ?? editor.rig.likelySkeleton(editor)
        start()
    }

    private var scene: DocumentSnapshot { editor.committedSnapshot }
    var figures: [SkeletonResource] { scene.skeletons.values.filter { !$0.joints.isEmpty }.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) } }
    var rig: SkeletonResource? { target.flatMap { scene.skeletons[$0] } }
    /// Why a bone has to stay.
    private(set) var reasons = [JointID: String]()
    private(set) var fixed = Set<JointID>()
    var fewest: Int { max(1, fixed.count) }
    var gone: Set<JointID> { result.map { Set($0.gone.map(\.bone)) } ?? marked }

    private func start() {
        guard let rig else { groups = []; total = 0; return }
        reasons = scene.bonesInUse(by: rig)
        fixed = Set(reasons.keys).union(rig.bodyBones)
        marked = []
        groups = rig.boneFamilies.map { .init(family: $0, needed: $0.bones.count(where: fixed.contains), keep: $0.bones.count) }
        total = rig.joints.count
        refresh()
    }

    func keep(_ count: Int, of group: String) {
        guard let i = groups.firstIndex(where: { $0.id == group }), groups[i].keep != count else { return }
        groups[i].keep = max(groups[i].needed, min(groups[i].family.bones.count, count))
        refresh()
    }

    func mark(_ bone: JointID) {
        // A bone that is needed stays, and the reason is what the click gives back.
        if let reason = reasons[bone] { problem = reason; return }
        if marked.remove(bone) == nil { marked.insert(bone) }
        refresh()
    }

    func startOver() { start() }

    var request: BoneReduction? {
        guard let rig else { return nil }
        var request = BoneReduction(remove: marked)
        // The groups come first. What the whole figure still has too many of goes after that.
        for group in groups where group.keep < group.family.bones.count { request.limits.append(.init(Set(group.family.bones), atMost: group.keep)) }
        if total < rig.joints.count { request.limits.append(.init(Set(rig.joints.map(\.id)), atMost: total)) }
        return request.remove.isEmpty && request.limits.isEmpty ? nil : request
    }

    /// Works it out a moment after the last change.
    func refresh() {
        task?.cancel()
        problem = nil
        guard let target, let request else { result = nil; isBusy = false; return }
        let scene = scene
        isBusy = true
        task = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) { try BoneReducer(target, in: scene, cancelled: { Task.isCancelled }).reduce(request) }
            do {
                let found = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                (result, revision, isBusy) = (found, scene.revision, false)
            } catch {
                guard !Task.isCancelled else { return }
                (result, problem, isBusy) = (nil, error.localizedDescription, false)
            }
        }
    }

    func stop() { task?.cancel() }

    var refusal: String? {
        if editor.hasActivePreview { return "Apply or cancel the active preview first." }
        if scene.isReadOnly { return "This project can only be read." }
        if isBusy { return "Looking at every clip" }
        return result == nil ? problem ?? "Say how many bones may stay, or click bones that should go." : nil
    }

    func apply() -> Bool {
        guard refusal == nil, let result else { return false }
        guard revision == scene.revision else { problem = "The project changed. The bones are worked out again."; refresh(); return false }
        guard editor.commit(result.command) else { problem = editor.statusBannerMessage ?? "The bones could not be changed."; return false }
        return true
    }
}
