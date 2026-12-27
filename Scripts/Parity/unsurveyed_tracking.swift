// Probe for camera motion without a survey. See docs/PARITY_TRACKING.md.
// It solves every project in a folder and freezes what the solver returned.
// It knows no truth, no expected outcome and no score. unsurveyed_tracking.py
// writes the inputs and judges the output.
import Foundation
import PolyCore
import PolyEvaluation
import simd

#if PARITY_STANDIN
let implementation = "stand-in"
#else
let implementation = "native"
#endif

// Counts may come as numbers or as the listed items.
func tally(_ value: Int) -> Int { value }
func tally<Items: Collection>(_ items: Items) -> Int { items.count }
func list(_ v: SIMD3<Double>) -> [Double] { [v.x,v.y,v.z] }

/// Applies the solution with the original draft to an empty document, then undoes and redoes it.
func bake(_ project: TrackingProject, _ poses: [TrackingPose]) throws -> [String:Bool] {
    let start = DocumentSnapshot.makeEmpty()
    let history = TransactionHistory(initialSnapshot:start)
    let command = try TrackingSolver.command(project,solution:poses,snapshot:start)
    guard history.commit(command:command).isCommitted else { return ["committed":false] }
    let done = history.currentSnapshot
    let clip = done.renderSettings.activeClipID.flatMap { done.clips[$0] }
    let camera = done.renderSettings.activeCameraID
    var places = [Keyframe](), turns = [Keyframe]()
    for track in clip?.tracks ?? [] {
        if let camera, track.target == .objectTranslation(camera) { places = track.keyframes }
        if let camera, track.target == .objectRotation(camera) { turns = track.keyframes }
    }
    let ticks = poses.map { project.rate.ticks(at:Int64($0.frame)) }
    let samePlaces = places.count == poses.count && zip(places,poses).allSatisfy { key, pose in
        if case .vec3(let v) = key.value { v == pose.transform.translation } else { false }
    }
    let sameTurns = turns.count == poses.count && zip(turns,poses).allSatisfy { key, pose in
        if case .quat(let q) = key.value { abs(abs(Quatd.dot(q,pose.transform.rotation)) - 1) < 1e-12 } else { false }
    }
    var result = [
        "committed":true,
        "originalDraft":done.tracking == project,
        "noInventedSurvey":done.tracking?.markers.allSatisfy { $0.position == nil } == true,
        "exactTicks":places.map(\.tick) == ticks && turns.map(\.tick) == ticks,
        "keysMatchPoses":samePlaces && sameTurns,
        "plateRate":clip?.action?.frameRate == project.rate,
    ]
    _ = try history.undo().get()
    result["undo"] = history.currentSnapshot.semanticHash() == start.semanticHash()
    _ = try history.redo().get()
    result["redo"] = history.currentSnapshot.semanticHash() == done.semanticHash()
    return result
}

func attempt(_ project: TrackingProject, _ frames: ClosedRange<Int>) -> Result<UnsurveyedTrackingSolution,Error> {
    Result { try TrackingSolver.solveUnsurveyed(project,frames:frames) }
}

let arguments = CommandLine.arguments
guard arguments.count == 5, let first = Int(arguments[3]), let last = Int(arguments[4]), first <= last else {
    print("Usage: unsurveyed_tracking INPUTS OUTPUTS FIRST LAST")
    exit(2)
}
let source = URL(fileURLWithPath:arguments[1]), output = URL(fileURLWithPath:arguments[2])
let files = try FileManager.default.contentsOfDirectory(at:source,includingPropertiesForKeys:nil)
    .filter { $0.lastPathComponent.hasSuffix(".tracking.json") }.sorted { $0.path < $1.path }
for file in files {
    let project = try JSONDecoder().decode(TrackingProject.self,from:Data(contentsOf:file))
    try project.validate()
    let start = ProcessInfo.processInfo.systemUptime
    let answer = attempt(project,first...last)
    var row: [String:Any] = ["implementation":implementation,"seconds":ProcessInfo.processInfo.systemUptime - start]
    let again = attempt(project,first...last)
    switch answer {
    case .failure(let error):
        row["status"] = "refused"
        row["error"] = error.localizedDescription
        row["typedError"] = error is TrackingError
        if case .failure(let other) = again { row["repeats"] = other.localizedDescription == error.localizedDescription }
        else { row["repeats"] = false }
    case .success(let solution):
        row["status"] = "solved"
        if case .success(let other) = again { row["repeats"] = other.poses == solution.poses && other.points == solution.points }
        else { row["repeats"] = false }
        row["poses"] = solution.poses.map { pose -> [String:Any] in
            let q = pose.transform.rotation
            return ["frame":pose.frame,"translation":list(pose.transform.translation),"rotation":[q.x,q.y,q.z,q.w],
                    "scale":list(pose.transform.scale),"inliers":pose.inliers,"rmsPixels":pose.rmsPixels,
                    "heldOutErrors":pose.heldOutErrors]
        }
        row["points"] = Dictionary(uniqueKeysWithValues:solution.points.map { ($0.key.uuidString,list($0.value)) })
        row["commonTracks"] = tally(solution.commonTracks)
        row["epipolarInliers"] = tally(solution.epipolarInliers)
        row["medianParallaxDegrees"] = solution.medianParallaxDegrees
        row["rejectedSamples"] = tally(solution.rejectedSamples)
        row["skippedTracks"] = tally(solution.skippedTracks)
        row["unscoredHeldOutTracks"] = tally(solution.unscoredHeldOutTracks)
        do { row["bake"] = try bake(project,solution.poses) } catch { row["bakeError"] = error.localizedDescription }
    }
    // Numbers that JSON cannot hold are a finding, not a crash.
    if !JSONSerialization.isValidJSONObject(row) {
        row = ["implementation":implementation,"status":"unreadable","error":"The solution holds numbers that are not finite."]
    }
    let name = file.lastPathComponent.replacingOccurrences(of:".tracking.json",with:".solution.json")
    try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]).write(to:output.appendingPathComponent(name))
}
