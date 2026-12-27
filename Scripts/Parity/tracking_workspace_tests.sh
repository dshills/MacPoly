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
    @Box var pendingSolve: MotionInput? = nil
    @Box var solution: MotionResult? = nil
    @Box var reviewed = false
    @Box var status = ""
    @Box var mode = PlateView.original
    @Box var plate: TrackedPlate? = nil
    @Box var frame = 0
    @Box var preview: Data? = nil
    @Box var output: LinearFilm? = nil
    var first = 0, last = 1, radius = 5, search = 8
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
                emit = $3 ~ /^(perform|setPlate|track|currentGeneration|trackingChanged|commitTracking|motionInput|solve|apply)[(<:]/
            if (emit) print
        }
    ' "$view"
    cat <<'SWIFT'
    static func main() async throws {
        var failures = [String]()
        let rate = try RationalRate(24)
        let lens = TrackingCamera(width:1280,height:720,focal:960)
        var project = TrackingProject(camera:lens,rate:rate)
        for i in 0..<48 {
            let depth = 3.5 + Double((i*i+7*i+13)%23)*0.27
            let point = SIMD3((Double(i%8)-3.5)*0.09*depth,(Double(i/8)-2.5)*0.08*depth,-depth)
            var marker = TrackingMarker(name:"T\(i)")
            for frame in 0...1 {
                let pose = Transform(translation:[0.75*Double(frame),0,0])
                let p = try lens.project(point,pose:pose)
                marker.put(.init(frame:frame,pixel:[p.x,p.y]))
            }
            project.markers.append(marker)
        }
        let camera = Probe(project), history = camera.editor.history
        camera.solve()
        await camera.job?.value
        precondition(camera.solution != nil, camera.status)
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
