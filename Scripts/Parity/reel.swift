// Q31–32. Stage the already migrated and edited projector with native light and motion.
import Foundation
import PolyCore
import PolyStorage
import simd

typealias V = SIMD3<Double>

@main struct Studio {
    static func main() throws {
        let dir = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        var doc = try PackageReader().read(at:dir.appendingPathComponent("Threaded.macpoly")).snapshot
        func insert(_ name: String, _ kind: ObjectKind, at: Transform, mesh: MeshHandle? = nil) throws -> ObjectID {
            let item = SceneObject(name:name,collectionID:doc.rootCollectionID,transform:at,kind:kind)
            doc = try DocumentReducer.apply(command:.addObject(object:item,mesh:mesh),to:doc,selection:.init()).get().snapshot
            return item.id
        }
        var tracks = [AnimationTrack]()
        let frames = Int(CommandLine.arguments[2])!
        for tag in ["Supply","Return"] {
            let members = doc.objectOrder.filter { doc.objects[$0]?.name.hasPrefix(tag) == true }
            guard members.count >= 12 else { throw CocoaError(.fileReadCorruptFile) }
            let center = V(tag == "Supply" ? -0.753:0.753,2.348,0.143)
            let pivot = try insert(tag+" spool",.empty,at:.init(translation:center))
            for member in members {
                let link = DocumentCommand.reparentObject(objectID:member,newParentID:pivot,preserveWorld:true)
                doc = try DocumentReducer.apply(command:link,to:doc,selection:.init()).get().snapshot
            }
            let turns = tag == "Supply" ? 1.0 : 0.93
            let keys: [Keyframe] = (0...frames).map { index in
                let q = Quatd(axis:[0,0,1],angleDegrees:360*turns*Double(index)/Double(frames))
                return Keyframe(tick:TimeClock.frameToTicks(frame:index,fps:24), value:.quat(q))
            }
            tracks.append(.init(target:.objectRotation(pivot),keyframes:keys))
        }
        let stage = MaterialResource(name:"Backdrop",baseColorFactor:[0.235,0.084,0.065,1],roughnessFactor:0.87)
        doc.materials[stage.id] = stage
        let floor = MeshHandle.cube(size:[42,0.1,42])
        _ = try insert("Stage",.mesh(.init(meshID:floor.meshID,materialSlots:[stage.id])),
                       at:.init(translation:[0,-0.051,0]),mesh:floor)
        let wall = MeshHandle.cube(size:[42,19,0.12])
        _ = try insert("Backdrop",.mesh(.init(meshID:wall.meshID,materialSlots:[stage.id])),
                       at:.init(translation:[0,3,-3.4]),mesh:wall)
        let target = V(0.17,1.50,0.0)
        let eye = V(4.15,3.13,7.97)
        let view = CameraMath.cameraWorldTransform(eye:eye,target:target)
        let camera = try insert("Matinee",.camera(.init(projection:.perspective(focalLengthMM:54))),at:view)
        var moves = [Keyframe](), pans = [Keyframe]()
        for i in 0...frames {
            let p = Double(i)/Double(frames)
            let at = V(eye.x - 5.4*p,eye.y+0.451*sin(.pi*p),sqrt(eye.x*eye.x+eye.z*eye.z-pow(eye.x-5.4*p,2)))
            let pose = CameraMath.cameraWorldTransform(eye:at,target:target)
            let tick = TimeClock.frameToTicks(frame:i,fps:24)
            moves.append(.init(tick:tick,value:.vec3(at)))
            pans.append(.init(tick:tick,value:.quat(pose.rotation)))
        }
        tracks.append(.init(target:.objectTranslation(camera),keyframes:moves))
        tracks.append(.init(target:.objectRotation(camera),keyframes:pans))
        let clip = AnimationClip(name:"Matinee",fps:24,startFrame:0,endFrame:frames-1,terminalKeyFrame:frames,tracks:tracks)
        doc.clips[clip.id] = clip
        doc.renderSettings = .init(width:1600,height:1100,activeCameraID:camera,activeClipID:clip.id)
        doc.environment = .init(backgroundColor:[0.217,0.283,0.395],ambientIntensity:0.24)
        doc.calibratedLighting = true
        for (name,point,power,tint) in [
            ("Key",V(-2.84,5.13,3.29),303.0,V(1,0.84,0.617)),
            ("Lens",V(4.36,3.69,1.51),171.0,V(0.768,0.881,1)),
            ("Rim",V(-0.1,3.6,-2.17),204.0,V(1,0.683,0.46))] {
            _ = try insert(name,.light(.init(kind:.area(width:1.7,height:2.26),color:tint,intensity:power)),
                           at:CameraMath.cameraWorldTransform(eye:point,target:target))
        }
        let url = dir.appendingPathComponent("Matinee.macpoly")
        _ = try PackageWriter().write(snapshot:doc,to:url)
        let copy = try PackageReader().read(at:url).snapshot
        guard copy.semanticHash() == doc.semanticHash() else { throw CocoaError(.fileWriteUnknown) }
        print("Matinee",clip.id.uuidString,copy.objects.count)
    }
}
