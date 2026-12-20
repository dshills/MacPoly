// End-to-end BVH proof. File and document operations use public native APIs.
import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

private struct Failure: Error { let reason: String }

private func require(_ ok: Bool,_ reason: String) throws {
    if !ok { throw Failure(reason: reason) }
}

private func measure(_ snapshot: DocumentSnapshot) throws -> [String:Any] {
    let rig = snapshot.skeletons.values.first!
    let clip = snapshot.clips.values.first!
    let eval = SceneEvaluator()
    let parents = Dictionary(uniqueKeysWithValues:rig.joints.map { j in
        (j.name,rig.joints.first(where: { $0.id == j.parentJointID })?.name ?? "")
    })
    let tips = Set(rig.joints.map(\.id)).subtracting(rig.joints.compactMap(\.parentJointID))
    func xyz(_ v: SIMD4<Double>) -> [Double] { [v.x,v.y,v.z] }
    var frames = [[String:[Double]]]()
    for f in clip.startFrame...clip.endFrame {
        let packet = eval.evaluate(snapshot:snapshot,clipID:clip.id,frame:f)
        try require(!packet.hasBlockingErrors && packet.skeletons.count == 1,"Skeleton evaluation failed")
        let matrices = packet.skeletons[0].jointWorldMatrices
        var pose = [String:[Double]]()
        for joint in rig.joints {
            let world = matrices[joint.id]!
            let relative = world * joint.inverseBindMatrix
            var row = xyz(world[3])
            for i in 0...2 { row += xyz(relative[i]) }
            if tips.contains(joint.id) { row += xyz(world * SIMD4(0,joint.boneLength,0,1)) }
            pose[joint.name] = row
        }
        frames.append(pose)
    }
    return ["parents":parents,"frames":frames,"fps":clip.preciseFPS,
            "keyCounts":clip.tracks.map { $0.keyframes.count }, "hash":snapshot.semanticHash()]
}

@main
struct Mocap {
    static func main() throws {
        let folder = URL(fileURLWithPath:CommandLine.arguments[1])
        let stem = CommandLine.arguments[2]
        let source = folder.appendingPathComponent(stem+".bvh")
        let axes = BVHCoordinates(up:stem == "Signal" ? .y : .z,unit:stem == "Signal" ? .centimetres : .metres)
        let capture = try BVHMotion.read(source,coordinates:axes)
        let blank = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot:blank)
        try require(history.commit(command:capture.command(in:blank)).isCommitted,"Capture was refused")
        let original = history.committedSnapshot
        _ = try history.undo().get()
        try require(history.committedSnapshot.semanticHash()==blank.semanticHash(),"Undo changed the empty template")
        _ = try history.redo().get()
        try require(history.committedSnapshot.semanticHash()==original.semanticHash(),"Redo changed the capture")
        let url = folder.appendingPathComponent(stem+".macpoly")
        _ = try PackageWriter().write(snapshot:history.committedSnapshot,to:url)
        let reopened = try PackageReader().read(at:url).snapshot
        try require(reopened.semanticHash()==original.semanticHash(),"Storage changed the capture")
        var report = try measure(reopened)
        report["notes"] = capture.notes
        if stem == "Signal" {
            for (target,coordinates) in [("Y",axes),("Z",BVHCoordinates(up:.z,unit:.metres))] {
                let encoded = try BVHMotion.encode(reopened,skeletonID:capture.skeleton.id,
                                                   clipID:capture.clip.id,coordinates:coordinates)
                let output = folder.appendingPathComponent(target+".bvh")
                try encoded.write(to:output)
                let readback = try BVHMotion.read(output,coordinates:coordinates)
                let restored = TransactionHistory(initialSnapshot:blank)
                try require(restored.commit(command:readback.command(in:blank)).isCommitted,"Readback was refused")
                report[target] = try measure(restored.committedSnapshot)
            }
        }
        try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys,.prettyPrinted])
            .write(to:folder.appendingPathComponent(stem+"-native.json"))
    }
}
