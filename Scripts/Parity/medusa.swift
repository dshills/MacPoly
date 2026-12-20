// W06. A swimming medusa with eight arms and a layered action.
import PolyExchange
import Foundation
import CryptoKit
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

struct Medusa {
    var scene = DocumentSnapshot.makeEmpty(name: "Medusa")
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

    // Two hundred rings of fifty samples per arm, fifteen joints each.
    let tau = 2 * Double.pi
    let arms = ObjectID()
    var rig = SkeletonResource(name: "Swimming rig")
    var shapes = [ShapeKey]()
    var master = AnimationClip(name: "Tide", fps: 24, startFrame: 0, endFrame: 239, terminalKeyFrame: 240)
    var waves = [AnimationTrack]()
    var curls = [AnimationTrack]()
    func keys(_ sample: (Double) -> KeyframeValue) -> [Keyframe] {
        stride(from: 0, through: 120, by: 6).map {
            Keyframe(tick: TimeClock.frameToTicks(frame: $0, fps: 24), value: sample(tau * Double($0) / 120))
        }
    }

    mutating func tentacles(_ coral: MaterialID, _ pearl: MaterialID) throws {
        var points = [V](), indices = [UInt32](), slots = [UInt32]()
        var influences = [VertexSkinInfluence]()
        var patches = [[Int: V]]()
        var controls = RigAuthoring(mode: .pose)
        var reach = [AnimationTrack]()
        for arm in 0..<8 {
            let a = tau * (Double(arm) + 0.5) / 8
            let radial = V(cos(a),0,sin(a)), side = V(-sin(a),0,cos(a))
            let depth = 2.0 + 0.28 * cos(3*a)
            func center(_ t: Double) -> V {
                let r = 0.58 + t * 0.67 + 0.12*sin(t*tau)
                return radial*r + side*(0.18*sin(t*tau + a) * t) + V(0,0.64 - depth*t,0)
            }
            var group = BoneCollection(name: "Arm \(arm+1)", joints: [])
            for i in 0..<15 {
                let t = Double(i)/14
                let delta = i == 0 ? center(0) : center(t) - center(Double(i-1)/14)
                let bone = JointNode(name: String(format: "Ray%02d.%02d", arm, i), parentJointID: group.joints.last,
                                     restLocalTransform: Transform(translation: delta), boneLength: depth/14)
                group.joints.append(bone.id)
                rig.joints.append(bone)
                if arm == 0 && i >= 11 { continue }
                let axis = side, gain = i == 0 ? 8.0 : 3.8
                let q = keys { phase in
                    .quat(Quatd(axis: axis, angleDegrees: gain * sin(phase + 2*a - t*5)))
                }
                waves.append(.init(target: .jointRotation(rig.id,bone.id), keyframes: q))
                if i % 3 == 0 {
                    let roll = keys { .quat(Quatd(axis: radial, angleDegrees: 7*cos($0 - t*5 + a))) }
                    curls.append(.init(target: .jointRotation(rig.id,bone.id), keyframes: roll))
                }
            }
            controls.collections.append(group)
            if arm == 0 {
                let target = add("Reach",.empty,at:center(1))
                rig.ikConstraints = [IKConstraint(endEffectorJointID: rig.joints[14].id, chainLength: 4,
                    targetObjectID: target, poleTargetPosition: V(3,0,1), maxIterations: 32)]
                let rest = center(1)
                reach.append(.init(target: .objectTranslation(target), keyframes: keys {
                    .vec3(rest + V(0.12*sin($0),0.19+0.11*cos($0),0.1*sin(2*$0)))
                }))
            }
            let start = points.count
            var patch = [Int: V]()
            for i in 0..<200 {
                let t = Double(i)/199
                let tangent = simd_normalize(center(t+0.0001)-center(t-0.0001))
                let u = simd_normalize(simd_cross(side,tangent)), v = simd_cross(tangent,u)
                let radius = (0.165-0.121*t) * sqrt(min(1, (1.001-t)*50))
                let step = min(13,Int(14*t)), f = Float(14*t-Double(step))
                let j = UInt16(arm*15+step)
                for k in 0..<50 {
                    let b = tau*Double(k)/50
                    let normal = u*cos(b)+v*sin(b)
                    if (34...52).contains(i) {
                        patch[points.count] = normal * (0.038*sin(.pi*Double(i-34)/18))
                    }
                    points.append(center(t)+normal*radius)
                    influences.append(.init(jointIndices:[j,j+1,0,0],weights:[1-f,f,0,0]))
                    if i == 199 { continue }
                    let p = UInt32(start + i*50 + k), q = UInt32(start + i*50 + (k+1)%50)
                    indices += [p,q,q+50,p,q+50,p+50]
                    let slot: UInt32 = (i > 140 && i%16 < 4) || (i > 56 && i < 62) ? 1 : 0
                    slots += [slot,slot]
                }
            }
            patches.append(patch)
        }
        let raw = try MeshHandle.buildFromRaw(positions:points,faceCornerCounts:[UInt32](repeating:3,count:slots.count),
            faceVertexIndices:indices,faceMaterialSlots:slots).get().mesh
        let mesh = try raw.setFaceAttributes(faceIDs:raw.faces.map(\.id),smooth:true).get().mesh
        let vertices = mesh.vertices
        guard vertices.count == 80_000, rig.joints.count == 120 else { throw Failure("Incorrect W06 counts") }
        let binding = MeshSkinBinding(skeletonID:rig.id, vertexWeights:
            Dictionary(uniqueKeysWithValues: zip(vertices.map(\.id),influences)))
        for (arm,patch) in patches.enumerated() {
            let deltas = Dictionary(uniqueKeysWithValues:patch.map { (vertices[$0.key].id,$0.value) })
            let shape = ShapeKey(name:"Flex\(arm)",vertexDeltas:deltas)
            shapes.append(shape)
            controls.correctives.append(.init(shapeKeyID:shape.id, jointID:rig.joints[15*arm].id,
                rotation:.identity,falloffDegrees:14,amplitude:0.75))
        }
        rig.rigAuthoring = controls
        rig.recomputeInverseBindMatrices()
        scene.skeletons[rig.id] = rig
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = "Arms"
        let data = MeshObjectData(meshID:mesh.meshID,materialSlots:[coral,pearl],skinBinding:binding,shapeKeys:shapes)
        add("Arms",.mesh(data),at:.zero,id:arms)
        var layers = [ActionLayer]()
        for (index,tracks) in [waves,curls,reach].enumerated() {
            let source = AnimationClip(name:["Swim","Ripple","Reach"][index], fps:24,startFrame:0,
                                       endFrame:119,terminalKeyFrame:120,tracks:tracks)
            scene.clips[source.id] = source
            let strip = ActionStrip(clip:source,end:master.terminalKeyTick,repeats:index == 1 ? 3 : 2,
                                   reversed:index == 1,mix:index == 1 ? .add : .replace)
            layers.append(.init(name:source.name,strips:[strip]))
        }
        master.action = ActionSettings(layers:layers)
        scene.clips[master.id] = master
        scene.renderSettings.activeClipID = master.id
        scene.propertyAnimation = PropertyAnimation(drivers:shapes.enumerated().map { i,shape in
            PropertyDriver(target:.init(arms.rawValue,.shapeWeight,element:shape.id.rawValue),
                expression:"0.41 + 0.34 * sin(2 * pi * time / 5 + \(i))")
        })
    }

    mutating func ocean() throws {
        let coral = finish("Hibiscus",[0.99,0.096,0.22],0.13,0.31)
        let pearl = finish("Pearl",[1,0.77,0.46],0.12,0.24)
        let peach = finish("Apricot",[1,0.295,0.135],0.08,0.29)
        let rose = finish("Rose",[0.84,0.025,0.119],0,0.42)
        let gold = finish("Amber",[1,0.49,0.08],0.31,0.25)
        let dark = finish("Midnight",[0.006,0.004,0.023],0.02,0.13)
        let sea = finish("Midwater",[0.004,0.075,0.175],0,0.85)
        let foam = finish("Plankton",[0.046,0.63,0.95],0.38,0.18)
        scene.materials[foam]?.emissiveFactor = V(0.01,0.20,0.31)
        scene.materials[pearl]?.emissiveFactor = V(0.41,0.16,0.03)
        try tentacles(coral,pearl)
        try shape("Bell",[1.105,0.994,1.05],peach,[0,1.115,0],rings:42)
        try shape("Skirt",[1.25,0.37,1.17],coral,[0,0.755,0],rings:32)
        for i in 0..<20 {
            let a = tau*Double(i)/20
            try shape("Ruffle",[0.234,0.19,0.235],i%2 == 0 ? peach : coral,
                      [1.058*cos(a),0.575,0.993*sin(a)])
            try shape("Pearl",[0.060,0.060,0.060],pearl,[1.23*cos(a),0.78,1.153*sin(a)],rings:9)
        }
        for s in [-1.0,1.0] {
            let x = 0.405*s
            try shape("Eye",[0.133,0.176,0.098],dark,[x,1.304,0.95],[0,s*15,0],rings:21)
            try shape("Glint",[0.038,0.038,0.023],pearl,[x-0.025,1.374,1.035],rings:10)
            try shape("Cheek",[0.139,0.067,0.042],rose,[s*0.638,1.136,0.86],[0,s*36,0])
            for i in 0..<3 {
                try shape("Freckle",[0.025,0.025,0.024],pearl,
                          [s*(0.53+Double(i)*0.083),1.135+(i == 1 ? 0.028 : 0),0.957-Double(i)*0.062],rings:8)
            }
        }
        for i in -10...10 {
            let t = Double(i)/10
            try shape("Smile",[0.024,0.026,0.024],dark,[t*0.136,1.163+0.067*t*t,1.04-0.01*t*t],rings:8)
        }
        for j in 0..<3 {
            for i in 0..<(12+j*4) {
                let a = tau*(Double(i)+0.5*Double(j))/Double(12+j*4), h = 0.88-Double(j)*0.127
                let d = sqrt(1-h*h)
                let r = i%3 == 0 ? 0.070 : 0.043
                try shape("Sunspot",V(repeating:r),j == 1 ? pearl : gold,
                          [1.09*cos(a)*d,1.115+0.985*h,1.04*sin(a)*d],rings:9)
            }
        }
        box("Sea",[32,24,0.1],sea,[0,0,-6])
        for i in 0..<64 {
            let k = Double(i)
            let x = (1.77+1.97*abs(sin(4.4*k)))*(i%2 == 0 ? -1.0 : 1.0)
            let r = 0.022+0.099*pow(abs(cos(k*8.71)),6)
            try shape("Bubble",V(repeating:r),foam,[x,3*sin(7.23*k),-0.5-3*abs(cos(k))],rings:10)
        }
        let camera = add("Reef",.camera(.init(projection:.perspective(focalLengthMM:54))),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:[1.18,0.025,11.2],target:[0,0.20,0]))
        scene.renderSettings = .init(width:1440,height:1152,activeCameraID:camera,activeClipID:master.id)
        scene.environment = .init(backgroundColor:[0.051,0.20,0.46],exposureStops:-0.34,ambientIntensity:0.39)
        add("Surface",.light(.init(kind:.directional,color:[1,0.82,0.69],intensity:3.96)),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:[-3,6,3],target:.zero))
        let rim = add("Tide",.light(.init(kind:.directional,color:[0.21,0.79,1],intensity:5.9)),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:[3,2,-4],target:.zero))
        scene.propertyAnimation?.drivers += [
            .init(target:.init(rim.rawValue,.lightIntensity), expression:"5.9 + sin(2*pi*time/5)"),
            .init(target:.init(coral.rawValue,.baseGreen),expression:"0.13 + 0.088 * cos(2*pi*time/5)")
        ]
    }
}

private struct Sample: Encodable {
    let frame: Int
    let heads: [String: V]
    let weights: [String: Double]
    let surface: [V]
}

private struct Workload {
    var samples = [String:[Double]]()
    var reference = [Sample]()
    mutating func measure<T>(_ key: String, _ block: () throws -> T) rethrows -> T {
        let t = DispatchTime.now().uptimeNanoseconds
        let result = try block()
        samples[key,default:[]].append(Double(DispatchTime.now().uptimeNanoseconds-t)/1e6)
        return result
    }

    mutating func run(_ doc: DocumentSnapshot, destination: URL, benchmark: Bool) throws {
        guard let clipID = doc.renderSettings.activeClipID, let clip = doc.clips[clipID],
              let arm = doc.objects.values.first(where: { $0.name == "Arms" })?.kind.meshData,
              let mesh = doc.meshes[arm.meshID], let binding = arm.skinBinding,
              let rig = doc.skeletons[binding.skeletonID], let target = rig.ikConstraints.first?.targetObjectID,
              let reach = doc.clips.values.first(where: { $0.name == "Reach" }),
              rig.joints.count == 120, binding.vertexWeights.count == 80_000,
              arm.shapeKeys.count == 8, clip.action?.layers.count == 3 else { throw Failure("Incomplete rig") }
        let frames = [0,1,24,59,60,79,80,119,120,121,159,160,179,180,211,239]
        for frame in (benchmark ? Array(0..<240) : frames) {
            let (pose, solved) = try measure("pose") {
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:doc,clipID:clipID,frame:frame)
                guard !result.hasErrors else { throw Failure("Pose \(frame): \(result.diagnostics)") }
                let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:doc,pose:result.pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig,pose:result.pose,objectWorldMatrices:world)
                guard solved.failure == nil else { throw Failure("Unsatisfied IK at frame \(frame)") }
                return (result.pose, solved)
            }
            let deformed = measure("deform") {
                SkinningEvaluator.deformMesh(baseMesh:mesh,meshWorldMatrix:matrix_identity_double4x4,shapeKeys:arm.shapeKeys,
                    skinBinding:binding,evaluatedSkeleton:solved,pose:pose,skeleton:rig)
            }
            let weights = SkinningEvaluator.correctedWeights(shapeKeys:arm.shapeKeys,skeleton:rig,evaluated:solved,pose:pose)
            guard weights.allSatisfy({ $0 > 0 }), deformed !== mesh else { throw Failure("Missing deformation \(frame)") }
            if frames.contains(frame) {
                let vertices = deformed.vertices
                reference.append(.init(frame:frame,heads:Dictionary(uniqueKeysWithValues:solved.bones.map { ($0.name,$0.headWorld) }),
                    weights:Dictionary(uniqueKeysWithValues:zip(arm.shapeKeys.map(\.name),weights)),
                    surface:stride(from:0,to:vertices.count,by:137).map { V(pgVec3d:vertices[$0].position) }))
            }
        }
        try JSONEncoder().encode(reference).write(to:destination.appendingPathComponent("Native.json"))
        let report = try measure("export") {
            try GLBExporter.exportGLB(snapshot:doc,to:destination.appendingPathComponent("Tide.glb"),
                options:GLBExportOptions(approvedLosses:[.animation,.materials,.lighting,.optics]))
        }
        guard report.requiredLossCodes.contains(.animation) else { throw Failure("Missing control loss") }
        for item in report.losses { print(item.code.rawValue, item.message) }
        if benchmark {
            let evaluator = SceneEvaluator()
            var order = Array(0..<240), seed: UInt64 = 421
            for i in (1..<240).reversed() {
                seed = seed &* 6364136223846793005 &+ 1
                order.swapAt(i,Int(seed % UInt64(i+1)))
            }
            for mode in ["playback","scrub"] {
                for frame in (mode == "scrub" ? order : Array(0..<240)) {
                    let packet = measure(mode) { evaluator.evaluate(snapshot:doc,clipID:clipID,frame:frame,quality:.full) }
                    guard !packet.hasBlockingErrors, packet.stats.visibleTriangleCount >= 159200 else {
                        throw Failure("Invalid mesh during \(mode) at \(frame)")
                    }
                }
            }
            var current = doc
            for frame in 0..<120 {
                let command = DocumentCommand.insertKeyframe(clipID:reach.id,target:.objectTranslation(target),
                    keyframe:.init(tick:reach.tick(atFrame:frame),value:.vec3([1.25,-1,Double(frame)/200])))
                let edit = try measure("keyEdit") {
                    try DocumentReducer.apply(command:command,to:current,selection:current.defaultInitialSelection).get()
                }
                current = edit.snapshot
            }
        }
        for key in samples.keys.sorted() {
            let ms = samples[key]!.sorted()
            print(key,ms.count,"median",ms[ms.count/2],"p95",ms[Int(ceil(Double(ms.count)*0.95))-1],"max",ms.last!)
        }
        try JSONEncoder().encode(samples).write(to:destination.appendingPathComponent("TimingMS.json"))
    }
}

@main enum Author {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Medusa failed: \(error)\n".utf8))
            exit(1)
        }
    }

    // Arm64 little-endian reference from the committed P09 fixture before
    // position-only cache identities. Compute canonical hashes outside timings.
    static func verifyDisplay(_ scene: DocumentSnapshot) throws {
        let evaluator = SceneEvaluator()
        var signatures = [String]()
        for frame in 0..<240 {
            let packet = evaluator.evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID,
                                            frame: frame, quality: .full)
            guard !packet.hasBlockingErrors, packet.stats.visibleTriangleCount >= 159_200,
                  let arm = packet.meshes.values.first(where: { $0.meshHandle.vertexCount == 80_000 }),
                  arm.evaluatedMeshHash == arm.meshHandle.contentHashHex else {
                throw Failure("Invalid arm packet at frame \(frame)")
            }
            var display = SHA256()
            func add<T>(_ buffer: UnsafeBufferPointer<T>) {
                display.update(bufferPointer: UnsafeRawBufferPointer(buffer))
            }
            add(arm.displayMesh.vertices)
            add(arm.displayMesh.indices)
            add(arm.displayMesh.submeshes)
            add(arm.displayMesh.wireIndices)
            let signature = Data(display.finalize()).base64EncodedString()
            signatures.append("\(frame) \(arm.canonicalContentKey) \(arm.evaluatedMeshHash) \(signature)")
        }
        let bytes = Data(signatures.joined(separator: "\n").utf8)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard digest == "b25ab7b035ebaa151fe0b4b6fff9e20802636b02d573d0990f322464a81c050a" else {
            throw Failure("Medusa display differs from the reference. Observed \(digest)")
        }
        print("240 frames matched canonical keys, meshes and display buffers", digest)
    }

    static func run() throws {
        if CommandLine.arguments[2] == "verify-display" {
            let saved = try PackageReader().read(at: URL(fileURLWithPath: "docs/milestones/P09-Medusa.macpoly")).snapshot
            try verifyDisplay(saved)
            return
        }
        let destination = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
        let url = destination.appendingPathComponent("Medusa.macpoly")
        if CommandLine.arguments[2] == "author" {
            var demo = Medusa()
            try demo.ocean()
            _ = try PackageWriter().write(snapshot:demo.scene,to:url)
        }
        let saved = try PackageReader().read(at:url).snapshot
        let packet = SceneEvaluator().evaluate(snapshot:saved,clipID:saved.renderSettings.activeClipID,frame:0,quality:.full)
        guard !packet.hasBlockingErrors else { throw Failure("Invalid scene \(packet.diagnostics.prefix(4))") }
        print("Reopened \(saved.objectOrder.count) objects, \(packet.stats.visibleTriangleCount) triangles")
        if CommandLine.arguments[2] != "author" {
            var probe = Workload()
            try probe.run(saved,destination:destination,benchmark:CommandLine.arguments[2] == "benchmark")
        }
    }
}
