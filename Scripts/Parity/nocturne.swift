// Nocturne, a hinged enamel butterfly with a procedurally placed star field.
import Foundation
import simd
import PolyGeometry
import PolyCore
import PolyEvaluation
import PolyStorage

typealias V = SIMD3<Double>
private let tau = Double.pi * 2

// Each inlay, bezel and bead remains a mesh island on the same rigid wing.
private struct Inlay {
    var points = [V](), indices = [UInt32](), sizes = [UInt32](), slots = [UInt32]()
    var joint = UInt16(0), weights = [VertexSkinInfluence]()
    mutating func point(_ p: V) {
        points.append(p)
        weights.append(.init(jointIndices:[joint,0,0,0],weights:[1,0,0,0]))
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
    func mesh() throws -> MeshHandle {
        let object = try MeshHandle.buildFromRaw(positions:points,faceCornerCounts:sizes,
            faceVertexIndices:indices,faceMaterialSlots:slots).get().mesh
        return try object.setFaceAttributes(faceIDs:object.faces.map(\.id),smooth:true).get().mesh
    }
}

// Radial cells made from individual curved strips, edged with separate gold wires.
private extension Inlay {
    mutating func wing(_ sign: Double, upper: Bool) {
        let rays = upper ? 8 : 7
        func profile(_ t:Double) -> V {
            if upper {
                let a = (3.0 + 67*t) * .pi / 180
                let length = 1.57 + 1.04*pow(sin(.pi*pow(t,0.82)),0.8) - 0.22*t
                let r = length - 0.048*pow(sin(.pi*t*Double(rays)),2)
                return V(cos(a)*r,sin(a)*r*0.94,0)
            }
            let a = (-74 + 79*t) * .pi / 180
            let r = 1.26 + 0.64*sin(.pi*t) - 0.105*pow(sin(.pi*t*Double(rays)),2)
            return V(cos(a)*r,sin(a)*r,0)
        }
        func at(_ t:Double, _ u:Double, _ lift:Double = 0) -> V {
            var p = profile(t)*u
            p.x = sign*(p.x+0.048)
            p.z = lift + (upper ? 0.075 : 0) + 0.19*sin(u*2.82) + 0.045*sin(.pi*t)
            return p
        }
        let steps = rays*10
        let bands:[Double] = [0.018,0.09,0.18,0.29,0.4,0.51,0.61,0.71,0.745,0.81,0.86,0.93,1]
        let start = points.count, stride = bands.count
        for i in 0...steps {
            let t = Double(i)/Double(steps)
            for (j,u) in bands.enumerated() {
                point(at(t,u))
                if i == steps || j+1 == stride { continue }
                let a = start + i*stride+j
                var paint: UInt32 = 1
                let end = abs(2*(Double(i%10)+0.5)/10-1)
                if j > 0 && j < 8 && end < 0.88 && i > 1 && i < steps-2 {
                    paint = upper ? (j<4 ? 3 : j<7 ? 2 : 4) : (j<4 ? 5 : 6)
                }
                if sign > 0 { face(paint,a,a+1,a+stride+1,a+stride) }
                else { face(paint,a,a+stride,a+stride+1,a+1) }
            }
        }
        for u in [0.745,1.0] {
            wire((0...steps).map { at(Double($0)/Double(steps),u,0.008) },u==1 ? 0.021 : 0.009,0)
        }
        for j in 0...rays {
            let t = Double(j)/Double(rays)
            wire(bands.map { at(t,$0,0.008) }, j == 0 || j == rays ? 0.018 : 0.009,0)
            if j == rays { break }
            let mid = (Double(j)+0.5)/Double(rays)
            let dir = profile(mid), angle = atan2(dir.y,sign*dir.x)
            let p = at(mid,0.86,0.016)
            let r = 0.043 + 0.023*sin(.pi*mid)
            bead(p,V(r*1.42,r,0.025),0,angle:angle)
            bead(p+[0,0,0.016],V(r*1.19,r*0.8,0.022),upper ? 7 : 4,angle:angle)
            bead(at(mid,0.956,0.019),V(repeating:0.023),7,n:10)
        }
    }
}

@main struct Nocturne {
    static func main() throws {
        var scene = DocumentSnapshot.makeEmpty(name:"Nocturne")
        let out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let origin = scene.rootCollectionID
        var palette = [MaterialID]()
        func finish(_ name:String, _ rgb:V, _ metal:Double, _ rough:Double, glow:V = .zero) {
            let m = MaterialResource(name:name,baseColorFactor:SIMD4(rgb,1),metallicFactor:metal,
                                     roughnessFactor:rough,emissiveFactor:glow,doubleSided:true)
            scene.materials[m.id] = m
            palette.append(m.id)
        }
        finish("Spun gold",[0.94,0.53,0.145],0.86,0.23)
        finish("Obsidian",[0.012,0.019,0.039],0.51,0.28)
        finish("Fire opal",[0.9,0.102,0.018],0.26,0.28)
        finish("Garnet",[0.51,0.019,0.039],0.36,0.27)
        finish("Marigold",[1,0.41,0.044],0.24,0.31)
        finish("Lapis",[0.007,0.067,0.17],0.32,0.22)
        finish("Kingfisher",[0.009,0.47,0.44],0.35,0.25)
        finish("Pearl",[0.97,0.82,0.61],0.17,0.27)
        finish("Night silk",[0.0035,0.021,0.032],0.04,0.84)
        finish("Stars",[0.68,0.58,0.36],0.54,0.28,glow:[0.37,0.25,0.1])
        @discardableResult func add(_ name:String, _ kind:ObjectKind, _ tr:Transform = .identity) -> ObjectID {
            let item = SceneObject(name:name,collectionID:origin,childOrder:scene.objectOrder.count,transform:tr,kind:kind)
            scene.objects[item.id] = item
            scene.objectOrder.append(item.id)
            scene.collections[origin]?.objectIDs.append(item.id)
            return item.id
        }
        func part(_ name:String, _ mesh:MeshHandle, _ slots:[MaterialID], _ tr:Transform = .identity,
                  skin:MeshSkinBinding? = nil, graph:GeometryNodeGraph? = nil) {
            scene.meshes[mesh.meshID] = mesh
            scene.meshNames[mesh.meshID] = name
            var data = MeshObjectData(meshID:mesh.meshID,materialSlots:slots,skinBinding:skin)
            data.geometryGraph = graph
            add(name,.mesh(data),tr)
        }
        let core = JointNode(name:"Pin",restLocalTransform:Transform(translation:[0,-0.35,0]),boneLength:0.35)
        var rig = SkeletonResource(name:"Hinges")
        rig.joints = [core]
        rig.recomputeInverseBindMatrices()
        var clip = AnimationClip(name:"Nocturne",fps:24,startFrame:0,endFrame:71,terminalKeyFrame:72)
        var inlay = Inlay()
        for sign in [-1.0,1.0] {
            for upper in [true,false] {
                let bone = try rig.extrudeBone(from:core.id,endpoint:.tail,delta:[sign*1.5,upper ? 0.8 : -0.9,0],
                    name:(sign<0 ? "Left " : "Right ") + (upper ? "forewing" : "hindwing"))
                inlay.joint = UInt16(rig.joints.count-1)
                inlay.wing(sign,upper:upper)
                var keys = [Keyframe]()
                for i in stride(from:0,through:72,by:2) {
                    let cycle = tau*Double(i)/36 - (upper ? 0.0 : 0.43)
                    let tilt = 9 + (upper ? 44.0 : 32.0)*pow(0.5-0.5*cos(cycle),1.38)
                    let q = Quatd(axis:[0,1,0],angleDegrees:-sign*tilt)*bone.restLocalTransform.rotation
                    keys.append(.init(tick:TimeClock.frameToTicks(frame:i,fps:24),value:.quat(q),interpolation:.linear))
                }
                clip.tracks.append(.init(target:.jointRotation(rig.id,bone.id),keyframes:keys))
            }
        }
        inlay.joint = 0
        inlay.bead([0,0,0.19],[0.129,0.42,0.13],0,n:32)
        inlay.bead([0,0.025,0.26],[0.103,0.3,0.103],6,n:30)
        inlay.bead([0,0.386,0.2],[0.128,0.128,0.128],1,n:28)
        for side in [-1.0,1.0] {
            let tip: [V] = (0...48).map { i in
                let u = Double(i)/48
                return V(side*(0.07 + 0.51*u*u),0.402+0.73*u,0.22+0.16*sin(.pi*u))
            }
            inlay.wire(tip,0.014,0)
            inlay.bead(tip.last!,[0.046,0.046,0.046],7)
            inlay.bead([side*0.083,0.41,0.277],[0.038,0.054,0.035],0)
        }
        for i in 0..<10 {
            let r = 0.081 - 0.0047*Double(i)
            inlay.bead([0,-0.34-0.078*Double(i),0.203],[r,0.063,r],i%3 == 0 ? 0 : 5)
        }
        let insect = try inlay.mesh()
        let binding = MeshSkinBinding(skeletonID:rig.id,vertexWeights:
             Dictionary(uniqueKeysWithValues:zip(insect.vertices.map(\.id),inlay.weights)))
        scene.skeletons[rig.id] = rig
        scene.clips[clip.id] = clip
        part("Cloisonné",insect,palette,skin:binding)
        finish("Inlaid numerals",[0.97,0.56,0.127],0.64,0.38,glow:[0.081,0.039,0.008])
        var dialPalette = palette
        dialPalette[0] = palette.last!
        var dial = Inlay()
        for r in [1.9,2.32,2.384] {
            let circle = (0..<240).map { i -> V in
                let a = Double(i)*tau/240
                return V(r*cos(a),0.095+r*sin(a),-0.414)
            }
            dial.wire(circle,r==2.32 ? 0.015 : 0.007,0,loop:true)
        }
        for i in 0..<96 {
            let a = Double(i)*tau/96
            let axis = V(cos(a),sin(a),0)
            let center = V(0,0.095,-0.406)
            dial.wire([center+axis*2.32,center+axis*(i%4==0 ? 2.18 : 2.27)], i%4==0 ? 0.012 : 0.005,0)
            if i%8==0 { dial.bead(center+axis*2.1,V(repeating:0.034),7,n:12) }
        }
        part("Celestial dial",try dial.mesh(),dialPalette)
        part("Night silk",.cube(size:[14,10,0.1]),[palette[8]],Transform(translation:[0,0,-0.58]))
        let plane = MeshHandle.plane(width:8,depth:6)
        let field = GeometryNode(name:"Sky",kind:.groupInput,canvasPosition:[0,0])
        let scatter = GeometryNode(name:"Star spacing",kind:.distributePointsOnFaces,canvasPosition:[235,0],
            parameters:["count":.int(840),"seed":.int(581),"distanceMin":.float(0.235)])
        let star = GeometryNode(name:"Pearls",kind:.primitiveSphere,canvasPosition:[235,280],
            parameters:["radius":.float(0.012),"rings":.int(5),"segments":.int(10)])
        let dust = GeometryNode(name:"Pinpoints",kind:.instanceOnPoints,canvasPosition:[515,0],
            parameters:["seed":.int(421),"minScale":.float(0.32),"maxScale":.float(1.58)])
        let output = GeometryNode(name:"Stars",kind:.groupOutput,canvasPosition:[1000,0])
        func link(_ a:GeometryNode, _ b:GeometryNode, _ port:String = "Geometry") -> NodeLink {
            .init(fromNodeID:a.id,fromSocket:port == "Points" ? port : "Geometry",toNodeID:b.id,toSocket:port)
        }
        var graph = GeometryNodeGraph(name:"Fixed stars",nodes:[field,scatter,star,dust,output],
            links:[link(field,scatter),link(scatter,dust,"Points"),link(star,dust,"Instance"),link(dust,output)])
        try graph.insertRealization(depth:0)
        part("Fixed stars",plane,[palette[9]],Transform(translation:[0,0,-0.49],
             rotation:.fromEulerXYZDegrees([90,0,0])),graph:graph)
        let camera = add("Portrait",.camera(.init(projection:.perspective(focalLengthMM:66))),
            CameraMath.cameraWorldTransform(eye:[0,-1.32,12.25],target:[0,0.075,0]))
        scene.renderSettings = .init(width:1440,height:1080,activeCameraID:camera,activeClipID:clip.id)
        scene.environment = .init(backgroundColor:[0.036,0.044,0.068],exposureStops:0,ambientIntensity:0.28)
        scene.calibratedLighting = true
        let base = try PackageReader().read(at:URL(fileURLWithPath:"docs/milestones/Transit.macpoly")).snapshot
        scene.filmColor = base.filmColor
        func light(_ name:String,_ eye:V,_ power:Double,_ size:SIMD2<Double>,_ tint:V) {
            add(name,.light(.init(kind:.area(width:size.x,height:size.y),color:tint,intensity:power)),
                CameraMath.cameraWorldTransform(eye:eye,target:[0,0.3,0]))
        }
        light("Silk",[-2.8,3.0,4.72],600,[3.2,3.52],[1,0.83,0.69])
        light("Blue",[3.61,-1.6,3.6],350,[1.2,3.4],[0.63,0.86,1])
        light("Edge",[0,3.8,1.17],120,[3.3,0.48],[0.96,0.52,0.27])
        let file = out.appendingPathComponent("Nocturne.macpoly")
        let saved = try PackageWriter().write(snapshot:scene,to:file)
        let reopened = try PackageReader().read(at:file).snapshot
        precondition(saved.manifest.minimumReaderVersion == "1.12.0")
        precondition(Set(saved.manifest.requiredFeatures).isSuperset(of:["geometry-sockets.v1","connected-bones.v1"]))
        precondition(reopened.skeletons[rig.id] == rig)
        let stars = reopened.objects.values.compactMap { $0.kind.meshData?.geometryGraph }.first!
        let samples = try GeometryNodeEvaluator.evaluate(graph:stars,inputMesh:plane).get().distributedPoints
        var distance = Double.infinity
        for (index,sample) in samples.enumerated() {
            for other in samples.prefix(index) { distance = min(distance,simd_distance(sample.position,other.position)) }
        }
        precondition(samples.count>100 && distance>=0.235-1e-6)
        var maxDrift = 0.0
        for frame in 0...72 {
            let evaluated = AnimationEvaluator.evaluateWithDiagnostics(snapshot:reopened,clipID:clip.id,frame:frame)
            precondition(!evaluated.hasErrors)
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:reopened,pose:evaluated.pose)
            let bones = SkinningEvaluator.evaluateSkeleton(rig,pose:evaluated.pose,objectWorldMatrices:world)
            for joint in rig.joints.dropFirst() {
                let p = bones.jointWorldMatrices[joint.id]![3]
                maxDrift = max(maxDrift,simd_length(V(p.x,p.y,p.z)))
            }
        }
        precondition(maxDrift<1e-9)
        print("Stars",samples.count,"minimum distance",distance,"hinge drift",maxDrift,"wing vertices",insect.vertexCount)
    }
}
