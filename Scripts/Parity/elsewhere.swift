// Elsewhere. A world-space portal in a fluted stone gallery.
import Foundation
import simd
import PolyGeometry
import PolyCore
import PolyEvaluation
import PolyStorage

typealias V = SIMD3<Double>
private let tau = Double.pi * 2

private struct Form {
    var points = [V](), indices = [UInt32](), sizes = [UInt32](), slots = [UInt32]()
    mutating func point(_ p: V) {
        points.append(p)
    }
    mutating func face(_ slot: UInt32, _ ids: Int...) {
        indices += ids.map { UInt32($0) }
        sizes.append(UInt32(ids.count))
        slots.append(slot)
    }
    // Ellipsoid with a circular or elongated cross section. Rings share vertices.
    mutating func bead(_ p: V, _ radii: V, _ slot: UInt32, angle: Double = 0, n: Int = 18) {
        let base = points.count, rings = n/2
        let x = V(cos(angle),sin(angle),0)*radii.x
        let y = V(-sin(angle),cos(angle),0)*radii.y
        point(p-[0,0,radii.z])
        for j in 1..<rings {
            let b = Double.pi*(Double(j)/Double(rings)-0.5)
            for i in 0..<n {
                let a = tau*Double(i)/Double(n)
                let xy = x*cos(a) + y*sin(a)
                point(p + cos(b)*xy + V(0,0,sin(b)*radii.z))
            }
        }
        let top = points.count
        point(p+[0,0,radii.z])
        for i in 0..<n {
            let l = base+1+i, r = base+1+(i+1)%n
            face(slot,base,r,l)
            for j in 0..<(rings-2) {
                let a = l+j*n, b = r+j*n
                face(slot,a,b,b+n,a+n)
            }
            face(slot,l+(rings-2)*n,r+(rings-2)*n,top)
        }
    }
    mutating func wire(_ path:[V], _ radius:Double, _ slot:UInt32, loop:Bool = false) {
        let n = 8, first = points.count, count = path.count
        for (i,p) in path.enumerated() {
            let a = path[i == 0 ? (loop ? count-1 : 0) : i-1]
            let b = path[i+1 == count ? (loop ? 0 : i) : i+1]
            let tangent = simd_normalize(b-a)
            let u = simd_normalize(simd_cross(tangent,[0,0,1]))
            let v = simd_cross(tangent,u)
            for j in 0..<n {
                let angle = tau*Double(j)/Double(n)
                point(p + radius * (cos(angle)*u + sin(angle)*v))
                if !loop && i+1 == count { continue }
                let k = (j+1)%n, start = first+i*n, end = first+((i+1)%count)*n
                face(slot,start+j,start+k,end+k,end+j)
            }
        }
    }
    func mesh(smooth:Bool = false) throws -> MeshHandle {
        let object = try MeshHandle.buildFromRaw(positions:points,faceCornerCounts:sizes,
            faceVertexIndices:indices,faceMaterialSlots:slots).get().mesh
        guard smooth else { return object }
        return try object.setFaceAttributes(faceIDs:object.faces.map(\.id),smooth:true).get().mesh
    }
}

private extension Form {
    mutating func quad(_ a:V, _ b:V, _ c:V, _ d:V, _ slot:UInt32) {
        let i = points.count
        points += [a,b,c,d]
        face(slot,i,i+1,i+2,i+3)
    }
    mutating func panel(x:Double,y:Double,z:Double,w:Double,h:Double,slot:UInt32) {
        quad([x,y,z],[x+w,y,z],[x+w,y+h,z],[x,y+h,z],slot)
    }
    mutating func drum(y:Double, z:Double, r:Double, h:Double, slot:UInt32, x:Double = 0) {
        let n = 128
        for i in 0..<n {
            let a = Double(i)*tau/Double(n), b = Double(i+1)*tau/Double(n)
            let p = V(x+cos(a)*r,y,z+sin(a)*r), q = V(x+cos(b)*r,y,z+sin(b)*r)
            let v = V(0,h,0), k = points.count
            points += [p,q,p+v,q+v,V(x,y+h,z)]
            face(slot,k,k+2,k+3,k+1)
            face(slot,k+2,k+4,k+3)
        }
    }
}

@main struct Elsewhere {
    static func main() throws {
        var scene = DocumentSnapshot.makeEmpty(name:"Elsewhere")
        let root = scene.rootCollectionID
        let out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        var palette = [MaterialID]()
        @discardableResult func finish(_ name:String, _ rgb:V, _ rough:Double = 0.55, _ metal:Double = 0,
                                      glow:V = .zero) -> UInt32 {
            let m = MaterialResource(name:name,baseColorFactor:SIMD4(rgb,1),metallicFactor:metal,
                                     roughnessFactor:rough,emissiveFactor:glow,doubleSided:true)
            scene.materials[m.id] = m
            palette.append(m.id)
            return UInt32(palette.count-1)
        }
        func luminous(_ name:String,_ light:V) -> UInt32 { finish(name,.zero,1,glow:light) }
        @discardableResult func add(_ name:String,_ kind:ObjectKind,_ pose:Transform) -> ObjectID {
            let obj = SceneObject(name:name,collectionID:root,childOrder:scene.objectOrder.count,transform:pose,kind:kind)
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[root]?.objectIDs.append(obj.id)
            return obj.id
        }
        @discardableResult func place(_ name:String,_ form:Form,_ pos:V = .zero,smooth:Bool = false) throws -> ObjectID {
            let mesh = try form.mesh(smooth:smooth)
            scene.meshes[mesh.meshID] = mesh
            scene.meshNames[mesh.meshID] = name
            return add(name,.mesh(.init(meshID:mesh.meshID,materialSlots:palette)),.init(translation:pos))
        }
        let marble = finish("Green onyx",[0.012,0.064,0.07],0.18,0.12)
        let clay = finish("Burnished red clay",[0.34,0.053,0.027],0.67)
        let travertine = finish("Travertine",[0.82,0.56,0.36])
        let gold = finish("Vermeil",[0.98,0.47,0.13],0.22,0.9)
        let pool = finish("Still water",[0.006,0.035,0.071],0.073,0.42)
        let led = luminous("Filament",[5,2.3,0.86])
        var room = Form()
        room.panel(x:-9,y:0,z:-0.18,w:18,h:10,slot:clay)
        room.quad([-9,0,10],[9,0,10],[9,0,-1],[-9,0,-1],pool)
        for level in 0..<5 {
            let y = Double(level)*0.145, radius = 2.94-Double(level)*0.245
            room.drum(y:y,z:0,r:radius,h:0.145,slot:marble)
            room.drum(y:y+0.097,z:0,r:radius+0.003,h:0.019,slot:gold)
        }
        for side in [-1.0,1.0] {
            for j in 0..<21 {
                let x = side*(2.5+Double(j)*0.153)
                room.drum(y:0,z:-0.14,r:0.074,h:6.8,slot:clay,x:x)
            }
            let x = 2.93*side
            room.drum(y:0,z:0.97,r:0.41,h:1.1,slot:travertine,x:x)
            room.drum(y:1.1,z:0.97,r:0.415,h:0.038,slot:gold,x:x)
        }
        // Slatted skylight beyond the camera frustum.
        for i in 0..<5 {
            let x = -6.3 + 1.36*Double(i)
            room.quad([x,5.94,-0.1],[x+0.32,5.94,-0.1],[x+0.32,5.94,4],[x,5.94,4],marble)
        }
        try place("The colonnade",room)
        var planets = Form()
        for side in [-1.0,1.0] {
            planets.bead([side*2.93,1.516,0.97],V(repeating:0.38),gold,n:72)
        }
        try place("Equinox",planets,smooth:true)
        func arch(_ r:Double,_ z:Double) -> [V] {
            var path = [V(r,0.716,z)]
            for i in 0...128 {
                let angle = Double(i)*Double.pi/128
                path.append([r*cos(angle),3+r*sin(angle),z])
            }
            return path+[V(-r,0.716,z)]
        }
        var frame = Form(), trim = Form()
        let profiles:[(Double,Double,UInt32)] = [
            (1.5,0.01,marble),(1.5,0.29,marble),(1.56,0.35,marble),
            (1.73,0.35,gold),(1.76,0.32,marble),(1.77,0.12,marble),
            (1.84,0.12,marble),(1.87,0.085,marble),(1.87,-0.17,marble)]
        for i in 1..<profiles.count {
            let a = arch(profiles[i-1].0,profiles[i-1].1), b = arch(profiles[i].0,profiles[i].1)
            for j in 1..<a.count { frame.quad(a[j-1],b[j-1],b[j],a[j],profiles[i-1].2) }
        }
        try place("Architrave",frame)
        for (r,z,w,m) in [(1.51,0.33,0.019,led),(1.6,0.35,0.013,gold),(1.69,0.35,0.013,gold),
                          (1.81,0.12,0.022,gold),(2.1,-0.16,0.017,gold),(2.19,-0.16,0.008,gold)] {
            trim.wire(arch(r,z),w,m)
        }
        for i in 0...48 {
            let a = Double(i)*Double.pi/48
            let r = i%4 == 0 ? 0.039 : 0.016
            trim.bead([1.645*cos(a),3+1.645*sin(a),0.352],V(repeating:r),gold,n:10)
        }
        try place("Celestial index",trim,smooth:true)
        let portal = MaterialResource(name:"Aperture",shaderGraph:RayPortal.graph(offset:[32,0,0],direction:[0,0,-1]))
        scene.materials[portal.id] = portal
        var gate = Form()
        gate.point([0,2.5,0])
        gate.points += arch(1.51,0)
        for i in 1..<gate.points.count { gate.face(UInt32(palette.count),0,i,i+1 == gate.points.count ? 1 : i+1) }
        palette.append(portal.id)
        try place("Passage",gate)
        palette.removeLast()

        // A second, physically separate set. The exit direction makes an
        // orthographic window even when the hall is viewed in perspective.
        var horizon = Form()
        for i in 0..<48 {
            let t = Double(i)/47
            let sky = V(2.95,0.91,0.17)*(1-t) + V(0.074,0.013,0.062)*t
            let slot = luminous("Afterglow \(i)",sky)
            horizon.panel(x:-2,y:1.75+Double(i)*0.064,z:-3,w:4,h:0.0642,slot:slot)
        }
        let glow = luminous("Daystar",[5.9,3.94,1.33])
        var sun = Form()
        sun.bead(.zero,[0.55,0.55,0.02],glow,n:88)
        let daystar = try place("Daystar",sun,[32.25,3.13,-2.6])
        var clip = AnimationClip(name:"Sol",fps:24,startFrame:0,endFrame:71)
        func animate(_ id:ObjectID, _ a:V,_ b:V) {
            clip.tracks.append(.init(target:.objectTranslation(id),keyframes:[
                .init(tick:clip.tick(atFrame:0),value:.vec3(a),interpolation:.linear),
                .init(tick:clip.tick(atFrame:71),value:.vec3(b),interpolation:.linear)]))
        }
        animate(daystar,[32.34,2.21,-2.6],[32.17,3.55,-2.6])
        let swatches = [V(0.65,0.13,0.09),V(0.32,0.038,0.059),V(0.085,0.017,0.059),V(0.016,0.017,0.061)]
        for k in 0..<4 {
            let j = Double(k)
            let slot = luminous("Foothills \(k)",swatches[k])
            func ridge(_ x:Double) -> Double {
                let t = 3.8*x+3*j
                let waves = 0.12*cos(t)+0.057*sin(2.85*t)+0.014*sin(10*t)
                return max(1.78,2.3-0.19*j+0.41*abs(x+0.15*cos(j))+waves)
            }
            for i in 0..<384 {
                let x = Double(i)/96-2, y = Double(i+1)/96-2, z = -2+j*0.21
                horizon.quad([x,1.61,z],[y,1.61,z],[y,ridge(y),z],[x,ridge(x),z],slot)
            }
        }
        let water = luminous("Indigo",[0.013,0.045,0.108])
        horizon.panel(x:-2,y:0.5,z:-1,w:4,h:1.35,slot:water)
        let glints = [luminous("Rose",[1.35,0.29,0.16]),luminous("Amber",[3.2,1.23,0.39]),
                      luminous("Blue",[0.068,0.18,0.31]),luminous("Coral",[0.38,0.09,0.104])]
        var state: UInt64 = 45
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1
            return Double(state >> 32) / Double(UInt32.max)
        }
        var reflections = Form()
        for i in 0..<620 {
            let y = 0.6+1.24*random(), w = 0.03+0.25*random()*random()
            let x = random()*3.6-1.8
            let slot = abs(x-0.24) < 0.34*random() ? (random()<0.45 ? 0 : 1) : (random()<0.78 ? 2 : 3)
            reflections.panel(x:x-w/2,y:y,z:-0.95+Double(i)*0.0004,w:w,h:0.001+0.012*random(),slot:glints[slot])
        }
        try place("The strait",horizon,[32,0,0])
        let ripple = try place("Sun trail",reflections,[32,0,0])
        animate(ripple,[32.1,0,0],[31.93,0,0])
        var birds = Form()
        for _ in 0...6 {
            let x = random()*0.66, y = random()*0.42
            let w = 0.076+random()*0.082
            for d in [-1.0,1.0] {
                let k = birds.points.count
                birds.points += [[x,y,0],[x+d*w*0.42,y+w*0.46,0],[x+d*w,y+w*0.49,0],[x+d*w*0.42,y+w*0.26,0]]
                if d < 0 { birds.face(marble,k,k+1,k+2,k+3) }
                else { birds.face(marble,k+3,k+2,k+1,k) }
            }
        }
        let gulls = try place("Northbound",birds,[31.03,3.19,-0.5])
        animate(gulls,[30.04,2.76,-0.5],[31.92,3.52,-0.5])
        let camera = add("Gallery",.camera(.init(projection:.perspective(focalLengthMM:36.5))),
            CameraMath.cameraWorldTransform(eye:[0,2.08,10],target:[0,2.17,0]))
        animate(camera,[0,2.08,10.82],[0,2.08,9.81])
        scene.clips[clip.id] = clip
        scene.renderSettings = .init(width:1600,height:1080,activeCameraID:camera,activeClipID:clip.id)
        scene.environment = .init(backgroundColor:[0.12,0.19,0.24],exposureStops:0,ambientIntensity:0.18)
        scene.calibratedLighting = true
        scene.filmColor = try PackageReader().read(at:URL(fileURLWithPath:"docs/milestones/Transit.macpoly")).snapshot.filmColor
        func light(_ name:String,_ eye:V,_ power:Double,_ size:SIMD2<Double>,_ tint:V) {
            add(name,.light(.init(kind:.area(width:size.x,height:size.y),color:tint,intensity:power)),
                CameraMath.cameraWorldTransform(eye:eye,target:[0,1.8,0]))
        }
        light("Sun shaft",[-5.3,6.65,2.8],1250,[0.76,0.64],[1,0.79,0.51])
        light("Fill",[4.6,3,3],112,[1.5,4],[0.47,0.75,1])
        light("Lantern",[0,3.92,0.98],38,[2.1,0.52],[1,0.43,0.13])
        scene.shaderAOVs = [.init(name:"Solar",kind:.color,source:.emission,materialID:palette[Int(glow)]),
                            .init(name:"Polish",kind:.value,source:.metallic)]
        let package = out.appendingPathComponent("Elsewhere.macpoly")
        _ = try PackageWriter().write(snapshot:scene,to:package)
        let reopened = try PackageReader().read(at:package)
        precondition(!reopened.requiresRepair && reopened.snapshot.shaderAOVs == scene.shaderAOVs)
        print(reopened.manifest.requiredFeatures)
    }
}
