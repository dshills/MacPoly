#!/bin/bash
# CPU-only. Pass the checkout's warmed Debug products directory. No application or window.
set -euo pipefail
cd "$(dirname "$0")/../.."
products=${1:-.build/DerivedData/Build/Products/Debug}
view=Sources/MacPoly/TrackingWorkspaceView.swift
mkdir -p .build/tmp
work=$(mktemp -d "$PWD/.build/tmp/tracking-workspace.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export TMPDIR="$PWD/.build/tmp/" HOME="$work" CFFIXED_USER_HOME="$work"
export MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_SIMULATE_NO_METAL=1

# The handlers are private to the SwiftUI view. Compile them verbatim with
# reference-backed state and a separately refreshable display snapshot.
{
    printf 'import %s\n' Foundation CryptoKit PolyCore PolyEvaluation PolyMetal simd
    sed -n '/^private enum PlateView:/,/^struct TrackingWorkspaceView:/ { /^struct TrackingWorkspaceView:/!p; }' "$view"
    cat <<'SWIFT'
@propertyWrapper private final class Box<T> {
    var wrappedValue: T
    init(wrappedValue: T) { self.wrappedValue = wrappedValue }
}

@MainActor private final class Editor {
    var snapshot = DocumentSnapshot.makeEmpty()
    lazy var history = TransactionHistory(initialSnapshot:snapshot)
    var committedSnapshot: DocumentSnapshot { history.committedSnapshot }
    var hasActivePreview: Bool { history.hasActivePreview }
    var activeMeshObjectData: Bool? { nil }
    var activeObject: SceneObject? { nil }
    func commit(_ command: DocumentCommand) -> Bool {
        guard history.commit(command:command).isCommitted else { return false }
        snapshot = committedSnapshot
        return true
    }
}

@main @MainActor private struct Probe {
    let editor = Editor()
    @Box var source: TrackingSource
    @Box var draft: TrackingProject
    @Box var job: Task<Void,Never>? = nil
    @Box var request = UUID()
    @Box var pendingMotion: MotionInput? = nil
    @Box var solution: MotionResult? = nil
    @Box var reviewed = false
    @Box var status = ""
    @Box var mode = PlateView.original
    @Box var plate: TrackedPlate? = nil
    @Box var frame = 0
    @Box var preview: Data? = nil
    @Box var output: LinearFilm? = nil
    @Box var selected: UUID? = nil
    @Box var first = 0
    @Box var last = 1
    var radius = 5, search = 8
    let markerDrag: UUID? = nil
    let editingMask = false, motionMode = MotionMode.unsurveyed
    func dismiss() {}
    init(_ project: TrackingProject) {
        editor.snapshot.tracking = project
        _source = Box(wrappedValue:TrackingSource(editor.committedSnapshot))
        _draft = Box(wrappedValue:project)
    }
SWIFT
    awk '
        /^struct TrackingWorkspaceView:/,/^}/ {
            if (/^    private (func|var) /)
                emit = $3 ~ /^(cancel|perform|setPlate|track|currentGeneration|trackingChanged|commitTracking|motionInput|motionInputChanged|currentSolution|canApply|inspectMarker|solve|apply)[(<:]/
            if (emit) print
        }
    ' "$view"
    cat <<'SWIFT'
    private static func shot(frames: ClosedRange<Int>) throws -> TrackingProject {
        let rate = try RationalRate(24)
        let lens = TrackingCamera(width:1280,height:720,focal:960)
        var project = TrackingProject(camera:lens,rate:rate)
        for i in 0..<48 {
            let depth = 3.5 + Double((i*i+7*i+13)%23)*0.27
            let point = SIMD3((Double(i%8)-3.5)*0.09*depth,(Double(i/8)-2.5)*0.08*depth,-depth)
            var marker = TrackingMarker(name:"T\(i)")
            for frame in frames {
                let t = Double(frame-frames.lowerBound)/Double(frames.count-1)
                let pose = Transform(translation:[0.75*t,0,0])
                let p = try lens.project(point,pose:pose)
                marker.put(.init(frame:frame,pixel:[p.x,p.y]))
            }
            project.markers.append(marker)
        }
        return project
    }

    private static func reviewMarkers(at url: URL) async throws {
        var project = try shot(frames:11...22)
        func writePlate(_ gray: Float) throws {
            let pixels = Array(repeating:SIMD4<Float>(gray,gray,gray,1),count:1280*720)
            try CompositeIO.png(SequenceMedia.film(width:1280,height:720,pixels:pixels)).write(to:url)
        }
        try writePlate(0.25)
        let original = try Data(contentsOf:url)
        let plate = try await TrackedPlate.load(url:url,frame:11,rate:project.rate)
        project.sourceDigest = plate.digest
        project.sourceName = url.lastPathComponent
        project.markers[0].samples[11].pixel += [-31,44] // excluded endpoint
        project.markers[1].samples[5].pixel += [23,-16]  // isolated rejection
        project.markers[2].enabled = false
        project.markers[3].samples[0].confidence = 0
        project.markers[11].samples[0].pixel.x += 24.6  // plausible depth, poor interior support
        project.markers[40].heldOut = true
        project.markers[40].samples[1].confidence = 0
        project.markers[40].samples.remove(at:2)
        project.markers[40].put(.init(frame:9,pixel:[10,10]))
        project.markers[41].heldOut = true
        project.markers[41].samples.removeSubrange(1...10)
        for i in [0,1,40] { project.markers[i].name = "Même nom" }
        let ids = project.markers.map(\.id)
        project.markers.reverse()
        let expected = try TrackingSolver.solveUnsurveyed(project,frames:11...22)
        let test = Probe(project), history = test.editor.history
        let token = history.request
        test.first = 11
        test.last = 22
        test.solve()
        await test.job?.value
        guard let solved = test.solution, let review = solved.review else { fatalError(test.status) }
        let rows = Dictionary(uniqueKeysWithValues:review.markers.map { ($0.id,$0) })
        precondition(rows[ids[0]]?.role == .skipped && rows[ids[0]]?.focus == 22)
        precondition(rows[ids[1]]?.role == .fitted && rows[ids[1]]?.rejected == [16])
        precondition(rows[ids[2]] == nil && rows[ids[3]]?.focus == 12 && rows[ids[4]] == nil)
        precondition(rows[ids[11]]?.role == .fitted && rows[ids[11]]?.focus == 11)
        precondition(rows[ids[40]]?.role == .heldOut && rows[ids[40]]?.focus == 14)
        precondition(rows[ids[41]]?.frames == [11,22] && rows[ids[41]]?.rejected == [])
        precondition(review.markers.flatMap(\.rejected).count == expected.rejectedSamples)
        precondition(solved.poses == expected.poses && !test.canApply(to:test.motionInput))

        // Reject stale popover actions, unobserved frames and disabled markers.
        test.inspectMarker(ids[0],at:22,reviewID:UUID())
        for frame in [9,12,13] { test.inspectMarker(ids[40],at:frame,reviewID:review.id) }
        test.inspectMarker(ids[2],at:11,reviewID:review.id)
        precondition(test.selected == nil && test.frame == 0)
        test.inspectMarker(ids[0],at:22,reviewID:review.id)
        precondition(test.selected == ids[0] && test.frame == 22 && test.plate == nil)
        test.setPlate(plate)
        test.mode = .rectified
        test.inspectMarker(ids[1],at:16,reviewID:review.id)
        await test.job?.value
        precondition(test.selected == ids[1] && test.frame == 16 && test.plate?.frame == 16, test.status)
        precondition(test.mode == .original && test.plate?.url == url && test.preview == test.plate?.preview)
        test.apply()
        precondition(!test.reviewed && history.undoCount == 0)
        test.reviewed = true
        test.inspectMarker(ids[40],at:14,reviewID:review.id)
        await test.job?.value
        precondition(test.selected == ids[40] && test.plate?.frame == 14 && test.canApply(to:test.motionInput))
        precondition(test.draft == project && test.solution?.poses == expected.poses && test.solution?.review?.id == review.id)
        precondition(history.accepts(token) && history.committedSnapshot.tracking == project && history.undoCount == 0)

        test.inspectMarker(ids[1],at:16,reviewID:review.id)
        let cancelled = test.job
        test.cancel()
        await cancelled?.value
        precondition(test.selected == ids[40] && test.plate?.frame == 14 && test.reviewed)
        try writePlate(0.75) // same URL and dimensions, different bytes
        test.inspectMarker(ids[1],at:16,reviewID:review.id)
        await test.job?.value
        precondition(test.status.contains("source changed") && test.selected == ids[40] && test.plate?.frame == 14)
        try original.write(to:url)
        test.inspectMarker(ids[1],at:16,reviewID:review.id)
        test.draft.camera.focal += 1 // before the main actor can publish or run onChange
        await test.job?.value
        precondition(test.selected == ids[40] && test.frame == 14 && test.plate?.frame == 14)
        precondition(test.currentSolution(for:test.motionInput) == nil && !test.canApply(to:test.motionInput))
        test.motionInputChanged(from:solved.input,to:test.motionInput)
        precondition(test.solution == nil && !test.reviewed && test.draft.camera.focal == project.camera.focal+1)
        test.inspectMarker(ids[0],at:22,reviewID:review.id)
        precondition(test.job == nil && test.selected == ids[40] && history.accepts(token))

        // A restored draft can produce the same poses, but an action from the
        // previous popover must not navigate the replacement solve.
        test.draft = project
        test.solve()
        await test.job?.value
        guard let replacement = test.solution, let current = replacement.review else { fatalError(test.status) }
        test.inspectMarker(ids[1],at:16,reviewID:review.id)
        precondition(current.id != review.id && test.job == nil && !test.reviewed)
        test.reviewed = true
        test.inspectMarker(ids[1],at:16,reviewID:current.id)
        let pending = test.job
        history.markSaved(revision:history.currentSnapshot.revision,newGeneration:1)
        test.motionInputChanged(from:replacement.input,to:test.motionInput)
        await pending?.value
        precondition(pending != nil && test.job == nil && test.pendingMotion == nil)
        precondition(test.solution == nil && !test.reviewed && !test.canApply(to:test.motionInput))
        precondition(test.selected == ids[40] && test.plate?.frame == 14 && history.undoCount == 0)
    }

    static func main() async throws {
        var failures = [String]()
        let project = try shot(frames:0...1)
        let rate = project.rate
        let camera = Probe(project), history = camera.editor.history
        camera.solve()
        await camera.job?.value
        precondition(camera.solution != nil, camera.status)
        precondition(camera.solution?.review?.markers.isEmpty == true)
        camera.reviewed = true
        history.markSaved(revision:history.currentSnapshot.revision,newGeneration:1)
        precondition(camera.editor.snapshot.generation == 0 && history.currentSnapshot.generation == 1)
        camera.apply()
        precondition(history.undoCount == 0, "A pre-save solve was applied")
        camera.solve()
        await camera.job?.value
        camera.reviewed = true
        camera.apply()
        if history.undoCount != 1 || history.currentSnapshot.clips.count != 1 {
            failures.append("Fresh solve refused after saving. \(camera.status)")
        }

        let pending = Probe(project)
        pending.solve()
        let saving = pending.editor.history
        saving.markSaved(revision:saving.currentSnapshot.revision,newGeneration:1)
        await pending.job?.value
        if pending.solution != nil { failures.append("Published a solve started before the save") }

        let conflict = Probe(project)
        conflict.solve()
        await conflict.job?.value
        precondition(conflict.solution != nil, conflict.status)
        conflict.reviewed = true
        let other = conflict.editor.history
        precondition(other.commit(command:.setTracking(nil)).isCommitted)
        let token = other.request
        conflict.apply()
        conflict.commitTracking(.setTracking(project))
        precondition(other.accepts(token) && other.committedSnapshot.tracking == nil, "Overwrote newer tracks")

        let url = URL(fileURLWithPath:CommandLine.arguments[1])
        try await reviewMarkers(at:url.deletingLastPathComponent().appendingPathComponent("review.png"))
        print("PASS marker review, source and frame navigation, consent, cancellation and stale review")
        let pixels: [SIMD4<Float>] = (0..<(80*60)).map { i in
            let v = Float((i*97 + (i*i)%139)%241)/241
            return SIMD4(v,v,v,1)
        }
        try CompositeIO.png(SequenceMedia.film(width:80,height:60,pixels:pixels)).write(to:url)
        let plate = try await TrackedPlate.load(url:url,frame:0,rate:rate)
        let marker = TrackingMarker(name:"Feature",samples:[.init(frame:0,pixel:[40.5,30.5])])
        let seed = TrackingProject(camera:.init(width:80,height:60,focal:960),rate:rate,
                                   sourceDigest:plate.digest,markers:[marker])
        for edit in [false,true] {
            let test = Probe(seed)
            test.plate = plate
            test.track()
            // No suspension on the main actor until after the delayed binding write.
            if edit { test.draft.camera.focal = 961 }
            let expected = test.draft
            await test.job?.value
            if edit {
                if test.draft != expected || test.plate?.frame != 0 {
                    failures.append("Track Range replaced a later focal edit or advanced the plate")
                }
                test.commitTracking(.setTracking(test.draft))
                if test.editor.committedSnapshot.tracking != expected || test.trackingChanged || test.editor.history.undoCount != 1 {
                    failures.append("Save Tracks did not retain the focal edit and refresh its baseline")
                }
            } else {
                precondition(test.plate?.frame == 1 && test.draft.markers[0].sample(at:1) != nil, test.status)
            }
        }
        for message in failures { print("FAIL",message) }
        if !failures.isEmpty { exit(1) }
        print("PASS stale and fresh solves after saving, external conflict, Track Range, delayed focal edit and self-save")
    }
}
SWIFT
} > "$work/check.swift"
swiftc -swift-version 6 -parse-as-library -j 1 -target arm64-apple-macos15.0 \
    -module-cache-path "$work/modules" -I Sources/PolyGeometry/include -I "$products" -L "$products" \
    -lPolyMetal -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ "$work/check.swift" -o "$work/check"
"$work/check" "$work/feature.png"
