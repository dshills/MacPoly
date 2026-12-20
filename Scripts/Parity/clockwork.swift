// An original, kinematically driven planetary gear assembly, with a stationary internal ring.
import Foundation
import simd
import PolyCore
import PolyStorage
import PolyEvaluation

func polar(_ radius:Double, _ angle:Double, _ z:Double = 0) -> V {
    [radius*cos(angle),radius*sin(angle),z]
}

// 20° involute, small circumferential backlash, 0.25 module tip clearance.
// Each rotor uses a regular bore and each internal gear has a circular housing.
func gear(_ count:Int, _ inner:Double, _ outer:Double, _ h:Double, internalRing:Bool = false) throws -> MeshHandle {
    let module = 0.1, pitch = module*Double(count)/2, half = Double.pi/Double(count)
    let angle = Double.pi/9, base = pitch*cos(angle)
    func involute(_ r:Double) -> Double {
        let a = acos(min(1,base/r))
        return tan(a)-a
    }
    let sign = internalRing ? -1.0 : 1.0
    let root = pitch-sign*1.25*module, tip = pitch+sign*module
    var perimeter = [(Double,Double)]()
    for i in 0..<count {
        let a = Double(i)*2*half
        var flank = [(Double,Double)]()
        for j in 0...6 {
            let bottom = max(root,base)
            let r = bottom+(tip-bottom)*Double(j)/6
            let theta = half*0.5-0.003/pitch + sign*(involute(pitch)-involute(r))
            flank.append((theta,r))
        }
        if root < base { flank.insert((flank[0].0+0.001,root),at:0) }
        perimeter.append((a-half,root))
        perimeter += flank.map { (a-$0.0,$0.1) }
        perimeter.append((a,tip))
        perimeter += flank.reversed().map { (a+$0.0,$0.1) }
    }
    return try rim(perimeter.map { angle,r in (angle,internalRing ? r : inner,internalRing ? outer : r) },h)
}

func rim(_ sections:[(Double,Double,Double)],_ h:Double) throws -> MeshHandle {
    var points = [V](), faces = [UInt32]()
    let chamfer = min(0.012,h*0.21)
    for (i,section) in sections.enumerated() {
        let (a,lo,hi) = section, b = min(chamfer,(hi-lo)*0.2)
        let z = h/2
        let profile = [P(lo+b,-z),P(hi-b,-z),P(hi,-z+b),P(hi,z-b),P(hi-b,z),P(lo+b,z),P(lo,z-b),P(lo,-z+b)]
        for j in 0..<8 {
            points.append(polar(profile[j].x,a,profile[j].y))
            let l = i*8, r = ((i+1)%sections.count)*8, k = (j+1)%8
            faces += [l+j,r+j,r+k,l+k].map(UInt32.init)
        }
    }
    return try MeshHandle.buildFromRaw(positions:points,faceCornerCounts:Array(repeating:4,count:faces.count/4),
                                       faceVertexIndices:faces).get().mesh
}

func bezel(_ inner:Double, _ outer:Double, _ height:Double) throws -> MeshHandle {
    try rim((0..<128).map { (Double($0)*tau/128,inner,outer) },height)
}

@main struct Clockwork {
    static func main() throws {
        var scene = DocumentSnapshot.makeEmpty(name:"Clockwork")
        let root = scene.rootCollectionID
        func finish(_ name:String,_ rgb:V,_ rough:Double,_ metal:Double = 0) -> MaterialID {
            let m = MaterialResource(name:name,baseColorFactor:SIMD4(rgb,1),metallicFactor:metal,
                                     roughnessFactor:rough,doubleSided:true)
            scene.materials[m.id] = m
            return m.id
        }
        let obsidian = finish("Gunmetal",[0.018,0.023,0.044],0.26,0.68)
        let blue = finish("Midnight enamel",[0.013,0.045,0.114],0.43,0.185)
        let brass = finish("Brass",[0.996,0.581,0.161],0.24,0.85)
        let cream = finish("Porcelain",[0.89,0.77,0.55],0.35,0.18)
        let ruby = finish("Ruby",[0.74,0.013,0.018],0.17,0.25)
        let copper = finish("Copper",[0.835,0.269,0.088],0.235,0.875)
        let silver = finish("Polished steel",[0.49,0.59,0.74],0.195,0.91)
        let table = finish("Velvet",[0.045,0.024,0.063],0.86)
        @discardableResult func add(_ name:String,_ kind:ObjectKind,_ pose:Transform,parent:ObjectID? = nil) -> ObjectID {
            let obj = SceneObject(name:name,collectionID:root,parentID:parent,childOrder:scene.objectOrder.count,
                                  transform:pose,kind:kind)
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[root]?.objectIDs.append(obj.id)
            return obj.id
        }
        var catalog = [String:MeshHandle]()
        @discardableResult func make(_ name:String,_ mesh:MeshHandle,_ color:MaterialID,
                                     _ position:V,_ parent:ObjectID? = nil,_ angle:Double = 0) -> ObjectID {
            if scene.meshes[mesh.meshID] == nil {
                scene.meshes[mesh.meshID] = mesh
                scene.meshNames[mesh.meshID] = name
            }
            let kind = ObjectKind.mesh(.init(meshID:mesh.meshID,materialSlots:[color]))
            return add(name,kind,.init(translation:position,rotation:Quatd(axis:[0,0,1],angleRadians:angle)),parent:parent)
        }
        func hub(_ name:String,_ r:Double,_ h:Double,_ material:MaterialID,_ point:V,_ parent:ObjectID? = nil) throws {
            let key = String(r)+"-"+String(h)
            if catalog[key] == nil { catalog[key] = try disk(r,h,0.018,r < 0.2 ? 32 : 128) }
            make(name,catalog[key]!,material,point,parent)
        }
        make("Velvet",.cube(size:[80,80,0.1]),table,[0,0,-0.57])
        try hub("Case",3.57,0.44,obsidian,[0,0,-0.3])
        try hub("Foot",3.58,0.068,brass,[0,0,-0.45])
        try hub("Dial",3.54,0.105,blue,[0,0,-0.041])
        make("Outer lip",try bezel(3.46,3.6,0.257),brass,[0,0,0.04])
        make("Inner lip",try bezel(3.414,3.463,0.14),silver,[0,0,0.046])
        make("Ring · 60",try gear(60,0,3.34,0.29,internalRing:true),brass,[0,0,0.229])
        make("Graduation",try bezel(3.189,3.316,0.023),blue,[0,0,0.38])
        make("Retaining wire",try bezel(3.159,3.181,0.025),copper,[0,0,0.385])
        let tick = MeshHandle.cube(size:[0.052,0.012,0.009])
        let major = MeshHandle.cube(size:[0.093,0.029,0.014])
        for i in 0..<120 {
            let a = tau*Double(i)/120
            make("Tick \(i)",i%10 == 0 ? major : tick,i%10 == 0 ? ruby : cream,polar(3.252,a,0.396),nil,a)
        }
        for (i,r) in [1.315,1.39,2.044,2.148,2.795,2.829].enumerated() {
            make("Inlay \(i)",try bezel(r,r+0.011,0.006),i == 2 || i == 3 ? silver : brass,[0,0,0.014])
        }
        let dash = MeshHandle.cube(size:[0.057,0.018,0.009])
        for j in 0..<72 {
            let a = tau*Double(j)/72
            make("Inner scale \(j)",dash,j%6 == 0 ? ruby : brass,polar(2.103,a,0.016),nil,a)
        }
        let drum = add("Carrier",.empty,.identity)
        let drive = make("Sun · 24",try gear(24,0.719,0,0.258),copper,[0,0,0.23])
        try hub("Sun enamel",0.741,0.157,blue,[0,0,0.026],drive)
        make("Golden rim",try bezel(0.69,0.77,0.051),brass,[0,0,0.121],drive)
        try hub("Drive spindle",0.228,0.134,brass,[0,0,0.15],drive)
        try hub("Drive jewel",0.151,0.074,ruby,[0,0,0.23],drive)
        let hour = MeshHandle.cube(size:[0.109,0.024,0.011])
        for j in 0..<12 {
            let a = tau*Double(j)/12
            make("Hour \(j)",hour,brass,polar(0.591,a,0.111),drive,a)
        }
        for j in 0..<6 {
            let a = tau*(0.5+Double(j))/6
            try hub("Sun hole \(j)",0.086,0.024,obsidian,polar(0.916,a,0.126),drive)
            try hub("Sun screw \(j)",0.051,0.022,silver,polar(0.916,a,0.143),drive)
        }
        let hand = MeshHandle.cube(size:[0.426,0.054,0.025])
        make("Indicator",hand,cream,[0.45,0,0.134],drive)
        let planet = try gear(18,0.475,0,0.248)
        let ring = try bezel(0.455,0.532,0.044)
        let slot = MeshHandle.cube(size:[0.175,0.026,0.012])
        let bridge = MeshHandle.cube(size:[2.1,0.245,0.06])
        let finishes = [ruby,blue,cream]
        var satellites = [ObjectID]()
        for i in 0..<3 {
            let a = tau*Double(i)/3
            make("Arm \(i)",bridge,brass,polar(1.05,a,0.054),drum,a)
            let body = make("Planet \(i) · 18",planet,brass,polar(2.1,a,0.23),drum,.pi/18)
            satellites.append(body)
            try hub("Planet \(i) enamel",0.483,0.193,finishes[i],[0,0,0.022],body)
            make("Planet \(i) rim",ring,silver,[0,0,0.118],body)
            try hub("Planet \(i) center",0.208,0.142,obsidian,[0,0,0.148],body)
            try hub("Planet \(i) bearing",0.144,0.083,silver,[0,0,0.225],body)
            make("Planet \(i) slot",slot,obsidian,[0,0,0.268],body,0.3)
            for j in 0..<6 {
                let t = tau*Double(j)/6
                try hub("Planet \(i) pin \(j)",0.047,0.035,j == 0 ? copper : brass,polar(0.339,t,0.127),body)
            }
        }
        var clip = AnimationClip(name:"Orbit",fps:24,startFrame:0,endFrame:143)
        // Ring speed = 0. Carrier speed = sun * 24/84. Planet rotations
        // are relative to their animated carrier, not to the world.
        func track(_ id:ObjectID, _ turns:Double, _ phase:Double = 0) {
            var keys = [Keyframe]()
            for frame in 0...143 {
                let a = phase+tau*turns*Double(frame)/144
                keys.append(.init(tick:clip.tick(atFrame:frame),
                                  value:.quat(.init(axis:[0,0,1],angleRadians:a)),interpolation:.linear))
            }
            clip.tracks.append(.init(target:.objectRotation(id),keyframes:keys))
        }
        track(drive,1.75)
        track(drum,0.5)
        for id in satellites { track(id,-5.0/3,.pi/18) }
        scene.clips[clip.id] = clip
        let camera = add("Macro",.camera(.init(projection:.perspective(focalLengthMM:53))),
            CameraMath.cameraWorldTransform(eye:[1.2,-7.53,11.25],target:[0,-0.49,0]))
        scene.renderSettings = .init(width:1600,height:1280,activeCameraID:camera,activeClipID:clip.id)
        scene.environment = .init(backgroundColor:[0.17,0.22,0.29],exposureStops:0,ambientIntensity:0.28)
        scene.calibratedLighting = true
        scene.filmColor = try PackageReader().read(at:URL(fileURLWithPath:"docs/milestones/Transit.macpoly")).snapshot.filmColor
        func light(_ name:String,_ eye:V,_ power:Double,_ size:P,_ tint:V) {
            add(name,.light(.init(kind:.area(width:size.x,height:size.y),color:tint,intensity:power)),
                CameraMath.cameraWorldTransform(eye:eye,target:[0,0,0.1]))
        }
        light("Key",[-4,2,6],910,[3.2,3.6],[1,0.82,0.56])
        light("Box",[3.5,3,5.1],430,[1.5,3.5],[0.52,0.79,1])
        light("Rim",[1.4,-4.6,1.7],340,[4,0.87],[1,0.48,0.23])
        let out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true).appendingPathComponent("Clockwork.macpoly")
        _ = try PackageWriter().write(snapshot:scene,to:out)
        let loaded = try PackageReader().read(at:out).snapshot
        var error = 0.0
        for frame in 0...143 {
            let evaluated = AnimationEvaluator.evaluateWithDiagnostics(snapshot:loaded,clipID:clip.id,frame:frame)
            precondition(!evaluated.hasErrors)
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:loaded,pose:evaluated.pose)
            let spin = tau*1.75*Double(frame)/144
            let carrier = 24*spin/84
            let planetAngle = carrier-24*(spin-carrier)/18+Double.pi/18
            for (i,id) in satellites.enumerated() {
                let center = world[id]![3], direction = world[id]![0]
                let expected = polar(2.1,carrier+tau*Double(i)/3,0.23)
                error = max(error,simd_distance(V(center.x,center.y,center.z),expected))
                error = max(error,simd_distance(V(direction.x,direction.y,direction.z),polar(1,planetAngle)))
            }
        }
        print("Stationary ring, 24/18/60 teeth, 144 frames. Maximum pose residual",error)
        precondition(error < 1e-7)
    }
}
