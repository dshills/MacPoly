// Two satellite carriers exchange the same pair of glass ornaments at frame 48.
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry
import PolyJobs
import PolyStorage

@main enum Handoff {
    typealias V = SIMD3<Double>
    static func tick(_ i: Int) -> Int64 { TimeClock.frameToTicks(frame: i, fps: 24) }

    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let input = URL(fileURLWithPath: "docs/milestones/Transit.macpoly", isDirectory: true)
        var doc = try PackageReader().read(at: input).snapshot
        let orbit = doc.objects.values.first { $0.name == "Ecliptic" }!
        let pair = doc.objectOrder.filter { doc.objects[$0]?.name == "Satellite" }
        let center = V(0,1.67,0)
        let angle = 19 * Double.pi / 180
        let equator = V(cos(angle),-sin(angle),0)
        let guide = V(sin(angle),cos(angle),0)
        let axis = V(0,0,1)
        precondition(pair.count == 2)
        func insert(_ name: String, _ kind: ObjectKind, _ orientation: Quatd) -> ObjectID {
            let root = doc.rootCollectionID
            let item = SceneObject(name:name, collectionID:root, childOrder:doc.objectOrder.count,
                                   transform: Transform(translation:center, rotation:orientation), kind:kind)
            doc.objects[item.id] = item
            doc.collections[root]?.objectIDs.append(item.id)
            doc.objectOrder.append(item.id)
            return item.id
        }
        let inclinations = [-9.0,28.0]
        var carriers = [ObjectID](), tracks = [AnimationTrack]()
        for (index, inclination) in inclinations.enumerated() {
            let rest = Quatd.fromEulerXYZDegrees([inclination,0,-19])
            if index == 1 { _ = insert("Crossing", orbit.kind, rest) }
            let carrier = insert(index == 0 ? "West" : "East", .empty, rest)
            carriers.append(carrier)
            let keys: [Keyframe] = stride(from:0, through:96, by:6).map { frame in
                let degrees = Double(max(0,min(48,frame-index*48))) * (index == 0 ? 7.5 : -7.5)
                let turn = Quatd(axis:V(0,1,0),angleDegrees:degrees)
                return Keyframe(tick:tick(frame),value:.quat(rest*turn),interpolation:.linear)
            }
            tracks.append(.init(target:.objectRotation(carrier),keyframes:keys))
        }
        guard let camera = doc.renderSettings.activeCameraID else { throw CompositeError("Missing camera") }
        var moves = [Keyframe](), turns = [Keyframe]()
        for frame in stride(from:0, through:96, by:4) {
            let t = Double(frame)/96
            let eye = V(0.94*cos(t * .pi),2.36 + 0.31*sin(t * .pi),8.56)
            let transform = CameraMath.cameraWorldTransform(eye:eye,target:V(0,1.185,0))
            moves.append(.init(tick:tick(frame),value:.vec3(eye),interpolation:.linear))
            turns.append(.init(tick:tick(frame),value:.quat(transform.rotation),interpolation:.linear))
        }
        tracks.append(.init(target:.objectTranslation(camera),keyframes:moves))
        tracks.append(.init(target:.objectRotation(camera),keyframes:turns))
        let clip = AnimationClip(name:"Crossing",fps:24,startFrame:0,endFrame:95,terminalKeyFrame:96,tracks:tracks)
        doc.clips[clip.id] = clip
        let w = 800, h = 560
        doc.renderSettings = .init(width:w,height:h,activeCameraID:doc.renderSettings.activeCameraID,activeClipID:clip.id)
        var curves = [PropertyCurve]()
        for owner in pair {
            for (k, carrier) in carriers.enumerated() {
                let bind = try ChildOfMotion.inverse(snapshot:doc,target:carrier,clipID:clip.id,frame:48)
                let constraint = ObjectConstraint(influence:k == 0 ? 1:0,kind:.childOf(targetObjectID:carrier,inverse:bind))
                doc.objects[owner]?.constraints.append(constraint)
                let path = AnimatedPath(owner.rawValue,.constraintInfluence,element:constraint.id)
                curves.append(.init(clipID:clip.id,target:path,keys:[
                    .init(tick:tick(47),value:.scalar(k == 0 ? 1:0)),
                    .init(tick:tick(48),value:.scalar(k == 0 ? 0:1))
                ]))
            }
        }
        doc.propertyAnimation = PropertyAnimation(curves:curves)
        let graph = CompositeGraph.denoising(canvas:.init(width:w,height:h),guidance:.suppressOutliers)
        doc.compositeGraph = graph
        let project = out.appendingPathComponent("Crossing.macpoly")
        let result = try PackageWriter().write(snapshot:doc,to:project)
        precondition(result.manifest.minimumReaderVersion == "1.12.0")
        precondition(Set(result.manifest.requiredFeatures).isSuperset(of:["child-of.v1","composite-denoise.v1"]))
        let saved = try PackageReader().read(at:project).snapshot
        precondition(saved.compositeGraph == graph)
        var worst = 0.0
        for frame in [48,0,95,47,49] + Array(0...95) {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot:saved,clipID:clip.id,frame:frame)
            precondition(!pose.hasErrors)
            let matrices = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:saved,pose:pose.pose)
            let tilt = inclinations[frame/48] * Double.pi / 180
            let a = Double(frame%48) * Double.pi / 24 * (frame < 48 ? 1 : -1)
            let direction = cos(a)*equator + sin(a)*(sin(tilt)*guide - cos(tilt)*axis)
            for (k,owner) in pair.enumerated() {
                let p = matrices[owner]![3]
                let expected = center + (k == 0 ? -1.566:1.566)*direction
                worst = max(worst,simd_distance(expected,V(p.x,p.y,p.z)))
            }
        }
        print("Maximum orbital error in metres",worst)
        if worst > 0.000001 { throw CompositeError("Check the two orbital tracks.") }
        try graph.encoded().write(to:out.appendingPathComponent("Clean.json"))
        for (file,generation,first,last) in [("job","Delivery",0,95),("test","Pilot",46,49)] {
            let shots = [
                DeliveryShot(name:"Camera",start:first,end:last,clip:clip.id,image:.exr,passes:true),
                DeliveryShot(name:"Clean",start:first,end:last,graph:"Clean.json",output:"Preview",
                             inputs:["Render":"Camera"],movie:.mp4H264,transfer:.rec709,useFilmColor:true)
            ]
            let plan = DeliveryPlan(package:project.lastPathComponent,generation:generation,
                                    width:w,height:h,shots:shots,rate:try .init(24),samples:128)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys,.prettyPrinted]
            try encoder.encode(plan).write(to:out.appendingPathComponent(file+".json"))
        }
    }
}
