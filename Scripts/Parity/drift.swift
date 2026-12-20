// W07 and Q23. Two independently animated scenes on a procedural plate.
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry
import PolyJobs
import PolyMetal
import PolyStorage

typealias V = SIMD3<Double>
private struct Drift {
    var scene = DocumentSnapshot.makeEmpty(name: "Drift")
    let near = CollectionID(), far = CollectionID(), lighting = CollectionID()
    let tau = Double.pi * 2
    var tracks = [AnimationTrack]()

    mutating func add(_ group: CollectionID, _ name: String, _ kind: ObjectKind, _ pose: Transform,
                      parent: ObjectID? = nil) -> ObjectID {
        let ob = SceneObject(name: name, collectionID: group, parentID: parent, childOrder: scene.objectOrder.count,
                             transform: pose, kind: kind)
        scene.objects[ob.id] = ob
        scene.collections[group]?.objectIDs.append(ob.id)
        scene.objectOrder.append(ob.id)
        return ob.id
    }

    mutating func material(_ name: String, _ color: V) -> MaterialID {
        let m = MaterialResource(name: name, baseColorFactor: SIMD4(color,1), metallicFactor: 0,
                                 roughnessFactor: 0.79, emissiveFactor: color * 0.17, doubleSided: true)
        scene.materials[m.id] = m
        return m.id
    }

    mutating func part(_ group: CollectionID, _ owner: ObjectID, _ name: String, _ mesh: MeshHandle,
                       _ slots: [MaterialID], _ pos: V = .zero, _ angles: V = .zero) {
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        _ = add(group, name, .mesh(.init(meshID: mesh.meshID, materialSlots: slots.map { $0 })),
                Transform(translation: pos, rotation: .fromEulerXYZDegrees(angles)), parent: owner)
    }

    mutating func balloon(_ name: String, _ group: CollectionID, _ palette: [MaterialID], _ scale: Double,
                          _ position: V, _ speed: Double, _ phase: Double) throws {
        let parent = add(group, name, .empty, .init(translation: position, scale: V(repeating: scale)))
        var positions = [Keyframe](), turns = [Keyframe]()
        for frame in stride(from: 0, through: 48, by: 2) {
            let t = Double(frame)/48
            let delta = V(speed * (t-0.5),0.145*sin(t*tau+phase),0)
            let tick = TimeClock.frameToTicks(frame: frame, fps: 24)
            positions.append(.init(tick: tick, value: .vec3(position + delta)))
            turns.append(.init(tick: tick, value: .quat(.fromEulerXYZDegrees([0,36*t,4*cos(t*tau+phase)]))))
        }
        tracks.append(.init(target: .objectTranslation(parent), keyframes: positions))
        tracks.append(.init(target: .objectRotation(parent), keyframes: turns))
        let n = 128
        var points = [V](), indexes = [UInt32](), slots = [UInt32]()
        for j in 0...32 {
            let a = Double(j)/32
            let radius = 0.032 + pow(sin(.pi*a),0.68) * (0.66 + a*0.49)
            let y = -0.982 + 2.16*a
            for i in 0..<n {
                let theta = tau*Double(i)/Double(n)
                let r = radius*(0.974-0.026*cos(16*theta))
                points.append([r*cos(theta),y,r*sin(theta)])
                if j == 0 { continue }
                let bottom = (j-1)*n
                let k = UInt32(bottom+i), l = UInt32(bottom+(i+1)%n), m = UInt32(n)
                indexes += [k,k+m,l+m,k,l+m,l]
                let slot: UInt32 = j < 4 || j > 30 || j == 9 || j == 24 ? 2 :
                    (j == 7 || j == 26 ? 1 : UInt32((i/8)%2))
                slots += [slot,slot]
            }
        }
        let raw = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3,count: slots.count),
                                              faceVertexIndices: indexes, faceMaterialSlots: slots).get().mesh
        let fabric = try raw.setFaceAttributes(faceIDs: raw.faces.map(\.id), smooth: true).get().mesh
        part(group, parent, "Silk", fabric, palette)
        let wood = palette[3]
        part(group,parent,"Basket",.cylinder(radius: 0.176,height: 0.22,segments: 12),[wood],[0,-1.408,0])
        for j in 0...2 {
            part(group,parent,"Braid",.cylinder(radius: 0.185,height: 0.024,segments: 12),
                 [palette[2]],[0,-1.30-0.09*Double(j),0])
        }
        for i in 0..<8 {
            let theta = tau*Double(i)/8
            part(group,parent,"Rope",.cylinder(radius: 0.009,height: 0.48,segments: 6),
                 [wood],[0.126*cos(theta),-1.10,0.126*sin(theta)])
        }
    }

    mutating func write(_ root: URL, count: Int) throws {
        let w = 800, h = 500
        for (id,name) in [(near,"Foreground"),(far,"Distance"),(lighting,"Lighting")] {
            scene.collections[id] = .init(id: id,name: name,parentID: scene.rootCollectionID)
            scene.collections[scene.rootCollectionID]?.childCollectionIDs.append(id)
        }
        let pearl = material("Cotton",[0.958,0.812,0.549])
        let gold = material("Saffron",[1.0,0.39,0.026])
        let wood = material("Wicker",[0.24,0.083,0.029])
        let red = material("Vermilion",[0.9,0.051,0.014])
        let blue = material("Peacock",[0.021,0.28,0.31])
        let mauve = material("Orchid",[0.59,0.12,0.31])
        try balloon("Aurora",near,[red,pearl,gold,wood],1.15,[-0.94,0.15,1.4],0.88,0)
        try balloon("Ocean",far,[blue,pearl,gold,wood],0.72,[1.63,0.36,-1.9],0.49,2.3)
        try balloon("Rose",far,[mauve,pearl,red,wood],0.42,[0.25,-0.59,-3.33],0.27,4.1)
        let camera = add(lighting,"Sunrise",.camera(.init(projection: .perspective(focalLengthMM: 50))),
                         CameraMath.cameraWorldTransform(eye: [0,0,11.4],target: .zero))
        scene.environment = .init(backgroundColor: [0.52,0.68,0.83],ambientIntensity: 0.23)
        scene.calibratedLighting = true
        for (color,eye,power) in [(V(1,0.87,0.69),V(4,3,3),2.58), (V(0.59,0.76,1),V(-4,0.6,0.4),1.11),
                                  (V(1,0.517,0.28),V(3,1,-3),3.58)] {
            _ = add(lighting,"Sun",.light(.init(kind:.directional,color:color,intensity:power)),
                    CameraMath.cameraWorldTransform(eye:eye,target:.zero))
        }
        let clip = AnimationClip(name:"Flight",fps:24,startFrame:0,endFrame:47,terminalKeyFrame:48,tracks:tracks)
        scene.clips[clip.id] = clip
        scene.renderSettings = .init(width:w,height:h,activeCameraID:camera,activeClipID:clip.id)
        let a = SceneDefinition(name:"Aurora",placements:[near:.identity,lighting:.identity],layer:.init(name:"Foreground"))
        let b = SceneDefinition(name:"Distance",placements:[far:.identity,lighting:.identity],layer:.init(name:"Distance"))
        var layout = SceneLayout(scene:a)
        layout.scenes.append(b)
        scene.sceneLayout = layout
        var graph = CompositeGraph.shot(canvas:.init(width:w,height:h))
        for index in graph.nodes.indices {
            switch graph.nodes[index].operation {
            case .ellipse:
                graph.nodes[index].operation = .ellipse(center:[290,247],radii:[212,239],feather:0.12,velocity:[0.82,0])
            case .blur:
                graph.nodes[index].operation = .blur(radius:1,edge:.clamp)
            default: break
            }
        }
        scene.compositeGraph = graph
        try graph.encoded().write(to:root.appendingPathComponent("Drift.json"))
        let file = root.appendingPathComponent("Drift.macpoly")
        _ = try PackageWriter().write(snapshot:scene,to:file)
        let saved = try PackageReader().read(at:file).snapshot
        guard saved.compositeGraph == graph else { throw CompositeError("Graph changed after reopening.") }
        let shots = [
            DeliveryShot(name:"Aurora",start:0,end:count-1,scene:a.id,clip:clip.id,image:.exr,passes:true),
            DeliveryShot(name:"Distance",start:0,end:count-1,scene:b.id,clip:clip.id,image:.exr,passes:true),
            DeliveryShot(name:"Flight",start:0,end:count-1,graph:"Drift.json",output:"Preview",
                         inputs:["SceneA":"Aurora","SceneB":"Distance"],files:["Plate":"Sunrise.exr"],
                         movie:.proRes4444,transfer:.rec709,timecodeStart:86400)
        ]
        let plan = DeliveryPlan(package:"Drift.macpoly",generation:"Print",width:w,height:h,shots:shots,
                                rate:try RationalRate(24),transparent:true,samples:24)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(plan).write(to:root.appendingPathComponent("job.json"))
        try plate(w,h,root)
    }

    func plate(_ w: Int, _ h: Int, _ root: URL) throws {
        let sky = V(0.032,0.196,0.374), haze = V(1.0,0.537,0.247)
        var pixels = [SIMD4<Float>]()
        let ridges = [V(0.518,0.302,0.314),V(0.274,0.182,0.281),V(0.108,0.114,0.2),V(0.043,0.057,0.119)]
        for y in 0..<h {
            let v = Double(y)/Double(h)
            for x in 0..<w {
                let u = Double(x)/Double(w)
                let r = hypot(u-0.794,(v-0.515)*Double(h)/Double(w))
                let t = min(1,v*1.42)
                var p = sky*(1-t)+haze*t+V(0.65,0.37,0.083)*exp(-9*r)
                if r < 0.092 { p = [1.44,1.13,0.68] }
                for i in 0..<4 {
                    let j = Double(i)
                    let hill = 0.62+j*0.108+sin(11*u+2*j)*0.063+sin(31*u-3*j)*0.022
                    let ridge = hill + sin(47*u+5*j)*0.009 + sin(119*u+4*j)*0.005
                    if v > ridge {
                        p = ridges[i] * (1 + 2*(v-ridge))
                    }
                }
                pixels.append(SIMD4(SIMD3<Float>(p),1))
            }
        }
        var film = LinearFilm(width:w,height:h)
        film.setRGBA("ViewLayer.Combined",pixels)
        try CompositeIO.write(film,to:root.appendingPathComponent("Sunrise.exr"))
    }
}

@main private enum Author {
    static func verify(_ root: URL) throws {
        let graph = try JSONDecoder().decode(CompositeGraph.self, from: Data(contentsOf: root.appendingPathComponent("Drift.json")))
        let first = try CompositeIO.read(from: root.appendingPathComponent("Print/Aurora-0000.exr"))
        let second = try CompositeIO.read(from: root.appendingPathComponent("Print/Distance-0000.exr"))
        let plate = try CompositeIO.read(from: root.appendingPathComponent("Sunrise.exr"))
        var inputs = [CompositeInput("SceneA"):first, CompositeInput("SceneB"):second, CompositeInput("Plate"):plate]
        let cpu = CompositeProcessor(cacheBytes: 0)
        let gpu = CompositeProcessor(kernel: try MetalCompositeKernel())
        let one = try cpu.render(graph:graph, frame:0, inputs:inputs, tileSize:max(first.width,first.height))
        let tiled = try gpu.render(graph:graph, frame:0, inputs:inputs, tileSize:127)
        let stats = gpu.statistics
        guard stats.gpuTiles > 0, let image = tiled["Beauty"], image == tiled["Preview"],
              let reference = one["Beauty"] else { throw CompositeError("Missing GPU output.") }
        var worst: Float = 0
        for channel in "RGBA" {
            let key = "ViewLayer.Combined." + String(channel)
            guard case .float(let a) = reference.channels[key], case .float(let b) = image.channels[key],
                  a.count == b.count else { throw CompositeError("Missing plane.") }
            for i in a.indices {
                let error = abs(a[i] - b[i]) / max(1, abs(a[i]))
                guard error <= 0.0001 else { throw CompositeError("Mismatch in \(key) at \(i).") }
                worst = max(worst,error)
            }
        }
        try CompositeIO.write(image, to: root.appendingPathComponent("Beauty.exr"))
        let key = "ViewLayer.Combined.R"
        guard case .float(var red) = plate.channels[key] else { throw CompositeError("Missing plate red.") }
        red[0] += 0.125
        inputs[CompositeInput("Plate")]?.channels[key] = .float(red)
        let edited = try gpu.render(graph:graph, frame:0, inputs:inputs, tileSize:127)
        guard let blur = graph.nodes.first(where: { $0.name == "Soften foreground" }),
              gpu.statistics.reused.contains(blur.id), !gpu.statistics.computed.contains(blur.id),
              edited["Beauty"] != image else { throw CompositeError("Unexpected invalidation.") }
        print("PASS \(stats.gpuTiles) GPU tiles, max normalized error \(worst), reused \(gpu.statistics.reusedTiles) tiles after a plate edit")
    }

    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        if CommandLine.arguments[2] == "verify" { try verify(root); return }
        let count = Int(CommandLine.arguments[2]) ?? 48
        guard (1...48).contains(count), !FileManager.default.fileExists(atPath:root.path) else {
            throw CompositeError("Supply an unused directory and a length from 1 through 48 frames.")
        }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var drift = Drift()
        try drift.write(root,count:count)
    }
}
