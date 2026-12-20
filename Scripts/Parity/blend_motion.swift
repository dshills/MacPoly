import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

@main enum MotionProbe {
    static func main() throws {
        let arg = CommandLine.arguments
        let url = URL(fileURLWithPath:arg[2])
        if arg[1] == "author" {
            try pendulum(url)
            return
        }
        let real = arg[1] == "milestone"
        let names = real ? (0..<12).map { "Bob "+String($0) } : ["Rail","Pivot","Rod","Bob"]
        let doc = try PackageReader().read(at:url).snapshot
        guard let id = doc.renderSettings.activeClipID, let c = doc.clips[id],
              c.startFrame == (real ? 0 : 1), c.endFrame == (real ? 143 : 25), c.fps == 24, doc.clips.count == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var samples = [String:[[Double]]]()
        for i in 0...(real ? 286 : 192) {
            let frame = real ? Double(i)/2 : 1+Double(i)/8
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:doc,clipID:id,
                tick:TimeClock.secondsToTicks(frame/24))
            guard !result.diagnostics.contains(where:{ $0.severity == .error }) else {
                throw PolyCoreError.invalidOperation("Invalid evaluated pose.")
            }
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:doc,pose:result.pose)
            for name in names {
                guard let obj = doc.objects.values.first(where:{ $0.name == name }), let m = world[obj.id] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                samples[name,default:[]].append((0..<16).map { m[$0%4][$0/4] })
            }
        }
        print(String(decoding:try JSONEncoder().encode(samples),as:UTF8.self))
    }

    static func pendulum(_ url: URL) throws {
        var doc = DocumentSnapshot.makeDefault(name:"Pendulum")
        let group = doc.rootCollectionID
        let rail = SceneObject(name:"Rail",collectionID:group,kind:.empty)
        let pivot = SceneObject(name:"Pivot",collectionID:group,parentID:rail.id,
                                transform:.init(translation:[0,2,0]),kind:.empty)
        guard let id = doc.objectOrder.first, var bob = doc.objects[id], bob.kind.meshData != nil else {
            throw CocoaError(.fileWriteUnknown)
        }
        bob.name = "Bob"
        bob.parentID = pivot.id
        bob.transform = .init(translation:[0,-2,0],scale:[0.17,0.17,0.17])
        doc.objects[id] = bob
        let rod = SceneObject(name:"Rod",collectionID:group,parentID:pivot.id,
                              transform:.init(translation:[0,-1,0],scale:[0.03,1,0.03]),kind:bob.kind)
        for obj in [rail,pivot,rod] {
            doc.objectOrder.append(obj.id)
            doc.objects[obj.id] = obj
            doc.collections[group]?.objectIDs.append(obj.id)
        }
        var clip = AnimationClip(name:"Pendulum",fps:24,startFrame:1,endFrame:25)
        let railKeys = [Keyframe(tick:clip.startTick,value:.vec3([-0.25,0,0]),interpolation:.cubicHermite,
                                 outTangent:[1,0,0]),
                        Keyframe(tick:clip.endTick,value:.vec3([0.25,0,0]),inTangent:[0,0,0])]
        var swing = [Keyframe]()
        for i in 0...8 {
            let q = Quatd(axis:[0,0,1],angleRadians:cos(Double(i)*Double.pi/4)*0.8)
            swing.append(.init(tick:clip.tick(atFrame:1+i*3),value:.quat(i == 2 ? q.negated : q)))
        }
        let sizes = [Keyframe(tick:clip.startTick,value:.vec3([0.17,0.17,0.17]),interpolation:.step),
                     Keyframe(tick:clip.tick(atFrame:13),value:.vec3([0.2,0.2,0.2])),
                     Keyframe(tick:clip.endTick,value:.vec3([0.17,0.17,0.17]))]
        clip.tracks = [.init(target:.objectTranslation(rail.id),keyframes:railKeys),
                       .init(target:.objectRotation(pivot.id),keyframes:swing),
                       .init(target:.objectScale(bob.id),keyframes:sizes)]
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        _ = try PackageWriter().write(snapshot:doc,to:url)
    }
}
