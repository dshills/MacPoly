// P16. A practical slate with editable type and an animated hinge.
import PolyExchange
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyGeometry

typealias V = SIMD3<Double>
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct Slate {
    var scene = DocumentSnapshot.makeEmpty(name: "Slate")
    mutating func finish(_ name: String, _ rgb: V, _ metallic: Double, _ roughness: Double) -> MaterialID {
        let m = MaterialResource(name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: metallic,
                                 roughnessFactor: roughness, doubleSided: true)
        scene.materials[m.id] = m
        return m.id
    }

    @discardableResult
    mutating func add(_ name: String, _ kind: ObjectKind, at p: V, _ angles: V = .zero, parent: ObjectID? = nil,
                      id: ObjectID = ObjectID(), hidden: Bool = false, transform: Transform? = nil) -> ObjectID {
        let root = scene.rootCollectionID
        let tr = transform ?? Transform(translation: p, rotation: .fromEulerXYZDegrees(angles))
        scene.objects[id] = SceneObject(id: id, name: name, collectionID: root, parentID: parent,
            childOrder: scene.objectOrder.count, transform: tr, viewportVisible: !hidden, renderVisible: !hidden, kind: kind)
        scene.collections[root]?.objectIDs.append(id)
        scene.objectOrder.append(id)
        return id
    }

    @discardableResult
    mutating func part(_ name: String, _ mesh: MeshHandle, _ material: MaterialID, _ p: V, _ angles: V = .zero,
                       parent: ObjectID? = nil, mods: [ModifierSpec] = [], id: ObjectID = ObjectID(),
                       hidden: Bool = false) -> ObjectID {
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [material], modifiers: mods)
        return add(name, .mesh(data), at: p, angles, parent: parent, id: id, hidden: hidden)
    }

    @discardableResult
    mutating func box(_ name: String, _ size: V, _ material: MaterialID, _ p: V,
                      edge: Double = 0, angles: V = .zero, parent: ObjectID? = nil) -> ObjectID {
        let mods = edge > 0 ? [ModifierSpec(kind: .bevel(width: edge, segments: 3, filter: .angle, angleDegrees: 30))] : []
        return part(name, .cube(size: size), material, p, angles, parent: parent, mods: mods)
    }

    mutating func disc(_ name: String, _ r: Double, _ h: Double, _ material: MaterialID, _ p: V,
                       _ angles: V = .zero, parent: ObjectID? = nil) {
        part(name, .cylinder(radius: r, height: h, segments: r > 0.5 ? 112 : 36), material, p, angles, parent: parent)
    }

    mutating func lettering(_ title:String,_ h:Double,_ color:MaterialID,_ p:V,bold:Bool = false) throws {
        let type = TextSource(text:title,fontName:bold ? "AvenirNext-Heavy" : "AvenirNext-DemiBold",
            heightMeters:h,depth:bold ? 0.035:0.012,bevelSize:bold ? 0.004:0.0015)
        guard type.fontDiagnostic == nil else { throw Failure("Missing typeface for the slate.") }
        let o = SceneObject(name:title,collectionID:scene.rootCollectionID,transform:Transform(translation:p),
            kind:.mesh(.init(meshID:MeshID(),materialSlots:[color])))
        scene = try DocumentReducer.apply(command:.addGeometry(object:o,source:.text(type)),to:scene,selection:.init()).get().snapshot
    }

    mutating func build(_ dest:URL) throws {
        let wood = finish("Cherry",[0.384,0.063,0.023],0.09,0.33)
        let ink = finish("Lacquer",[0.009,0.029,0.044],0.21,0.31)
        let cream = finish("Ivory",[0.992,0.843,0.628],0.07,0.38)
        let brass = finish("Brass",[0.872,0.443,0.126],0.71,0.27)
        let orange = finish("Vermilion",[0.96,0.127,0.025],0.16,0.28)
        let pale = finish("Celadon",[0.026,0.228,0.209],0.05,0.65)
        let teal = finish("Mint",[0.071,0.568,0.482],0.12,0.36)
        box("Backdrop",[46,28,0.2],pale,[0,5,-2.66])
        box("Table",[46,0.2,40],pale,[0,-0.1,1])
        box("Frame",[4.6,2.36,0.273],wood,[0,1.18,0],edge:0.053)
        box("Face",[4.54,2.288,0.066],ink,[0,1.18,0.13],edge:0.024)
        for y in [0.195,1.086,2.164] {
            box("Rule",[4.07,0.022,0.012],brass,[0,y,0.17],edge:0.004)
        }
        for x in [-0.727,0.727] { box("Rule",[0.022,0.89,0.012],brass,[x,0.64,0.17]) }
        let labels = ["S C E N E","T A K E","F P S"]
        for i in 0..<3 {
            let x = Double(i-1)*1.385
            try lettering(labels[i],0.128,teal,[x,0.843,0.17])
            try lettering(["16","01","24"][i],0.447,i == 0 ? orange:cream,[x,0.334,0.17],bold:true)
        }
        try lettering("MacPoly",0.691,cream,[0,1.334,0.17],bold:true)
        for x in [-2.13,2.13] {
            for y in [0.151,2.207] {
                disc("Fastener",0.042,0.023,brass,[x,y,0.17],[90,0,0])
                box("Slot",[0.046,0.006,0.007],ink,[x,y,0.182],angles:[0,0,x*13])
            }
        }
        let anchor = V(-2.05,2.702,0)
        let hinge = add("Clapper",.empty,at:anchor,[0,0,12])
        for n in 0...1 {
            let local = n == 1 ? anchor:V.zero
            let parent = n == 1 ? hinge:nil
            let y = n == 1 ? 2.879:2.529
            box("Rail",[4.593,0.326,0.294],ink,V(0,y,0)-local,edge:0.018,parent:parent)
            let base = MeshHandle.cube(size:[0.358,0.303,0.017])
            let m = try base.rebuildingWithPositions(base.vertices.map { item -> V in
                let p = V(pgVec3d:item.position)
                return V(p.x+p.y*(n == 0 ? 0.65:-0.65),p.y,p.z)
            }).get()
            for k in 0..<5 {
                let x = -1.461+0.836*Double(k)
                part("Chevron",m,k == 4 ? orange:cream,V(x,y,0.152)-local,parent:parent)
            }
        }
        disc("Pivot",0.278,0.091,brass,anchor+V(0,0,0.177),[90,0,0])
        disc("Pivot",0.196,0.037,ink,anchor+V(0,0,0.235),[90,0,0])
        disc("Pivot",0.129,0.091,brass,anchor+V(0,0,0.263),[90,0,0])
        box("Slot",[0.164,0.019,0.015],ink,anchor+V(0,0,0.307),edge:0.004,angles:[0,0,-29])
        let target = V(0,1.85,0), eye = V(2.91,3.26,10.46)
        let camera = add("Screen",.camera(.init(projection:.perspective(focalLengthMM:49))),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:eye,target:target))
        var keys = [Keyframe]()
        for (f,a) in [(0,12.0),(13,11.8),(18,0),(20,1.5),(22,0),(34,0),(47,12.0)] {
            keys.append(.init(tick:TimeClock.frameToTicks(frame:f,fps:24),value:.quat(.init(axis:[0,0,1],angleDegrees:a))))
        }
        let clip = AnimationClip(name:"Action",fps:24,startFrame:0,endFrame:47,terminalKeyFrame:48,
            tracks:[.init(target:.objectRotation(hinge),keyframes:keys)])
        scene.clips[clip.id] = clip
        scene.renderSettings = .init(width:1600,height:1000,activeCameraID:camera,activeClipID:clip.id)
        scene.calibratedLighting = true
        scene.environment = .init(backgroundColor:[0.528,0.625,0.811],ambientIntensity:0.29)
        for (name,p,watts,tint) in [("Key",V(-3.21,5.4,4),539.0,V(1,0.823,0.61)),
                                    ("Fill",V(4.2,2.44,3),173.0,V(0.8,0.95,1)),
                                    ("Rim",V(-0.96,5.69,-1.4),373.0,V(1,0.74,0.41))] {
            add(name,.light(.init(kind:.area(width:2.17,height:2.32),color:tint,intensity:watts)),at:.zero,
                transform:CameraMath.cameraWorldTransform(eye:p,target:target))
        }
        _ = try PackageWriter().write(snapshot:scene,to:dest)
        let reopened = try PackageReader().read(at:dest)
        guard reopened.snapshot.semanticHash() == scene.semanticHash() else { throw Failure("Persistent slate differs.") }
        print("Slate",clip.id.uuidString,scene.objects.count)
    }
}

@main enum Author {
    static func main() throws {
        let dest = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        guard !FileManager.default.fileExists(atPath:dest.path) else { throw Failure("Choose a new path.") }
        var maker = Slate()
        try maker.build(dest)
    }
}
