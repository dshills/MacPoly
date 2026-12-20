// Q29–30. Link an alpine cable car and append a second in a new livery.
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

struct Summit {
    var scene = DocumentSnapshot.makeEmpty(name: "Summit")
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

    func oval(_ axes: V, rings: UInt32 = 20) throws -> MeshHandle {
        let sphere = MeshHandle.uvSphere(segments: 2*rings, rings: rings)
        let mesh = try sphere.rebuildingWithPositions(sphere.vertices.map { V(pgVec3d:$0.position)*axes }).get()
        return try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh
    }

    mutating func shape(_ name: String, _ axes: V, _ color: MaterialID, _ center: V,
                        _ angles: V = .zero, rings: UInt32 = 16) throws {
        part(name, try oval(axes,rings:rings),color,center,angles)
    }

    mutating func cabin() -> (ObjectID,MaterialID) {
        let red = finish("Enamel",[0.73,0.042,0.028],0.15,0.22)
        let ivory = finish("Porcelain",[0.92,0.827,0.63],0.19,0.24)
        let ink = finish("Rubber",[0.013,0.024,0.052],0.2,0.34)
        let steel = finish("Chrome",[0.52,0.60,0.68],0.81,0.16)
        let glass = finish("Smoked glass",[0.015,0.094,0.168],0.22,0.09)
        let reflection = finish("Tint",[0.053,0.225,0.318],0.28,0.18)
        let parent = add("Cabin",.empty,at:.zero)
        func piece(_ n:String,_ size:V,_ pos:V,_ mat:MaterialID,_ radius:Double=0,_ roll:Double=0) {
            box(n,size,mat,pos,edge:radius,angles:[0,0,roll],parent:parent)
        }
        piece("Skirt",[1.42,0.38,0.904],[0,-0.354,0],red,0.104)
        piece("Bumper",[1.34,0.068,0.834],[0,-0.538,0],ink,0.027)
        piece("Cab",[1.371,0.712,0.855],[0,0.115,0],ivory,0.067)
        piece("Belt",[1.427,0.035,0.916],[0,-0.19,0],ivory,0.016)
        piece("Roof",[1.452,0.149,0.932],[0,0.445,0],red,0.05)
        piece("Air",[0.695,0.09,0.62],[0,0.534,0],ink,0.031)
        for side in [-1.0,1.0] {
            for x in [-0.45,0,0.45] {
                piece("Gasket",[0.42,0.5,0.042],[x,0.104,0.426*side],ink,0.018)
                piece("Window",[0.389,0.469,0.037],[x,0.104,0.442*side],glass,0.017)
                for (t,w) in [(-0.082,0.009),(-0.046,0.036)] {
                    piece("Glint",[w,0.422,0.006],[x+t,0.108,0.461*side],reflection,0.002,-18)
                }
            }
            piece("Windshield",[0.042,0.5,0.739],[0.685*side,0.104,0],ink,0.015)
            piece("Glass",[0.033,0.466,0.701],[0.703*side,0.104,0],glass,0.015)
            piece("Coupling",[0.046,0.555,0.074],[0,0.821,side*0.147],steel,0.012,9)
            for axle in [-0.15,0.15] {
                let x = axle-0.054
                for (mat,r,z) in [(ink,0.073,0.076),(steel,0.046,0.096)] {
                    part("Wheel",.cylinder(radius:r,height:0.035),mat,[x,1.112+0.19*x,side*z],[90,0,0],parent:parent)
                }
            }
            piece("Bogie",[0.494,0.065,0.033],[-0.054,1.053,side*0.13],ink,0.008,atan(0.19)*180/Double.pi)
        }
        for (x,h) in [(-0.104,0.082),(0.012,0.13),(0.115,0.063)] {
            for side in [-1.0,1.0] {
                piece("Peak",[0.027,1.27*h,0.013],[x+side*h*0.351,-0.4+h/2,0.456],ivory,0.004,side*35)
            }
        }
        return (parent,red)
    }

    mutating func theatre(_ folder:URL, _ count:Int) throws {
        var car = Summit()
        let (base,red) = car.cabin()
        let file = folder.appendingPathComponent("Cabin.macpoly")
        _ = try PackageWriter().write(snapshot:car.scene,to:file)
        var library = try LibraryArchive.read(file)
        func apply(_ command: DocumentCommand) throws {
            scene = try DocumentReducer.apply(command:command,to:scene,selection:.init()).get().snapshot
        }
        try apply(LibraryReview(url:file,mode:.link,destination:scene).command())
        let link = scene.libraryLinks[0]
        let near = link.localID(base)
        let paint = link.localID(red)
        scene.materials[paint]?.roughnessFactor = 0.16
        library.materials[red]?.roughnessFactor = 0.34
        library.materials[red]?.metallicFactor = 0.27
        _ = try PackageWriter().write(snapshot:library,to:file)
        let update = try LibraryReview(url:file,mode:.resync(link.id),destination:scene)
        guard update.plan.conflicts.count == 1, let conflict = update.plan.conflicts.first,
              conflict.field == "roughnessFactor" else { throw Failure("Missing library conflict") }
        try apply(update.command(resolutions:[conflict.id:.local]))
        let initial = Set(scene.materials.keys)
        try apply(LibraryReview(url:file,mode:.append,destination:scene).command())
        guard let far = scene.objects.values.first(where: { $0.name.hasPrefix("Cabin") && $0.id != near })?.id,
              let saffron = scene.materials.first(where: { !initial.contains($0.key) && $0.value.name.hasPrefix("Enamel") })?.key,
              scene.materials[paint]?.metallicFactor == 0.27, scene.materials[paint]?.roughnessFactor == 0.16 else {
            throw Failure("The second cabin or a material choice was lost.")
        }
        scene.materials[saffron]?.baseColorFactor = [0.985,0.466,0.038,1]
        var tracks = [AnimationTrack]()
        let cable = finish("Cable",[0.006,0.017,0.028],0.51,0.38)
        for (id,sign) in [(near,-1.0),(far,1.0)] {
            var keys = [Keyframe]()
            let z = -sign*0.79
            for frame in 0...count {
                let t = Double(frame)/Double(count)
                let x = sign * (1.39 - 2.78*t)
                let position = V(x,1.19+x*0.19,z)
                if frame == 0 { scene.objects[id]?.transform.translation = position }
                keys.append(.init(tick:TimeClock.frameToTicks(frame:frame,fps:24),value:.vec3(position)))
            }
            tracks.append(.init(target:.objectTranslation(id),keyframes:keys))
            box("Cable",[24,0.022,0.028],cable,[0,2.23,z],angles:[0,0,atan(0.19)*180/Double.pi])
        }
        let clip = AnimationClip(name:"Crossing",fps:24,startFrame:0,endFrame:count-1,terminalKeyFrame:count,tracks:tracks)
        scene.clips[clip.id] = clip
        let stone = finish("Slate",[0.099,0.254,0.361],0,0.94)
        let haze = finish("Blue hour",[0.251,0.464,0.588],0,0.91)
        let fir = finish("Fir",[0.006,0.128,0.109],0,0.83)
        let pine = finish("Pine",[0.023,0.251,0.178],0,0.75)
        let snow = finish("Snow",[0.88,0.948,1],0,0.78)
        let sky = finish("Atmosphere",[0.102,0.519,0.824],0,0.86)
        let sun = finish("Sun",[1,0.575,0.153],0,0.77)
        scene.materials[sun]?.emissiveFactor = [1.14,0.612,0.181]
        box("Sky",[48,32,0.05],sky,[0,4.1,-11.2])
        disc("Sun",0.751,0.05,sun,[-5.92,2.81,-10.82],[90,0,0])
        for (i,peak) in [V(-6.5,3.48,-7.1),V(2.6,3.17,-6.92),V(-0.48,2.27,-6.05),
                        V(-2.21,2.82,-5.03),V(-4.91,1.61,-3.68),V(1.86,1.656,-3.4)].enumerated() {
            let height = peak.y + 3.2
            let rot = V(0,Double(i)*23,0)
            part("Alp",.cone(radiusBottom:height*0.72,height:height,segments:7),i<3 ? haze:stone,
                 peak-V(0,height/2,0),rot)
            let cap = 0.677+0.203*Double(i%3)
            part("Glacier",.cone(radiusBottom:cap*0.721,height:cap,segments:7),snow,peak-V(0,cap/2-0.033,0),rot)
        }
        try shape("Hill",[5.4,1.89,2.46],snow,[3.6,-1.994,-1.12])
        try shape("Hill",[4.2,1.51,2.02],snow,[-3.3,-1.819,-0.212])
        for i in 0..<72 {
            let x = -4.3+Double((i*37)%73)*0.119
            let z = -1.92+Double((i*17)%83)*0.037
            let r = Double((i*13)%29)/29
            let hill = x>0 ? 1.89*sqrt(max(0,1-pow((x-3.6)/5.4,2)-pow((z+1.12)/2.46,2)))-1.994 :
                             1.51*sqrt(max(0,1-pow((x+3.3)/4.2,2)-pow((z+0.212)/2.02,2)))-1.819
            let h = (0.375+r*0.86)*(abs(x)<2 ? 0.59:1)
            part("Evergreen",.cone(radiusBottom:0.247*h,height:h,segments:9),i%3==0 ? pine:fir,
                 [x,hill+0.41*h,z])
            part("Snowdrift",.cone(radiusBottom:0.131*h,height:0.469*h,segments:9),snow,[x,hill+0.69*h,z])
        }
        let eye = V(2.29,2.46,8.28), target = V(0,1.16,0)
        let camera = add("Pass",.camera(.init(projection:.perspective(focalLengthMM:50))),at:.zero,
                         transform:CameraMath.cameraWorldTransform(eye:eye,target:target))
        scene.renderSettings = .init(width:1600,height:1000,activeCameraID:camera,activeClipID:clip.id)
        scene.environment = .init(backgroundColor:[0.542,0.769,0.936],ambientIntensity:0.31)
        scene.calibratedLighting = true
        for (name,at,watts,color) in [
            ("Sunlight",V(-4,7.2,3.32),657.0,V(1,0.85,0.624)),
            ("Skylight",V(3.49,4.56,1.68),187.0,V(0.74,0.9,1)),
            ("Rim",V(-1.82,5.51,-2.25),414.0,V(1,0.72,0.45))] {
            add(name,.light(.init(kind:.area(width:2.4,height:2.4),color:color,intensity:watts)),at:.zero,
                transform:CameraMath.cameraWorldTransform(eye:at,target:target))
        }
        let packed = try LibraryArchive.pack(scene,to:folder.appendingPathComponent("Summit.macpoly"))
        guard packed.materials[saffron]?.baseColorFactor.x == 0.985, packed.libraryLinks.count == 1 else {
            throw Failure("Lost local livery or library link")
        }
        for format in [ExchangeFormat.glb,.usdz] {
            let target = folder.appendingPathComponent("Cabin."+format.rawValue)
            let report = ExchangeRegistry.preflight(format,snapshot:library)
            guard !report.isBlocked else { throw ExchangeError.blocked(report) }
            print(format.rawValue,report.requiredLossCodes)
            try ExchangeRegistry.write(format,snapshot:library,to:target,approved:report.requiredLossCodes)
            let copy = try ExchangeRegistry.read(format,from:target,authorizedRoot:folder)
            guard copy.snapshot.meshes.count == library.meshes.count else { throw Failure("Missing cabin parts") }
        }
        print("Verified",packed.objects.count,"objects, one resolved conflict and two independent transfers")
    }
}

@main enum Author {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        guard let frames = Int(CommandLine.arguments[2]), (2...240).contains(frames),
              !FileManager.default.fileExists(atPath:root.path) else {
            throw Failure("Supply a fresh output directory and 2…240 frames.")
        }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var creator = Summit()
        try creator.theatre(root,frames)
    }
}
