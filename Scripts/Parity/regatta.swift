// W08. Reconstruct two fabric sails and a moving liquid surface from independent caches.
import PolyMetal
import PolyJobs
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

struct Regatta {
    var scene = DocumentSnapshot.makeEmpty(name: "Regatta")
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

    mutating func sail(_ name: String, _ sign: Double, _ span: Double, _ height: Double, _ colors: [MaterialID],
                       _ path: URL, _ frames: Int) throws -> (ObjectID,SolidSolver,SimulationCache) {
        let rows = 20, columns = 12
        var points = [V](), indices = [UInt32](), pins = [Int](), slots = [UInt32]()
        for j in 0...rows {
            let v = Double(j)/Double(rows)
            for i in 0...columns {
                let u = Double(i)/Double(columns)
                let x = sign * (0.032 + u*span*(1-0.94*v))
                let p = V(x,1.20+v*height,0.042*sin(.pi*u)*sin(.pi*v))
                if i == 0 || j == 0 && i == columns || j == rows { pins.append(points.count) }
                points.append(p)
                guard i > 0, j > 0 else { continue }
                let b = UInt32(j*(columns+1)+i), w = UInt32(columns+1)
                // Triangular panels can curl near the corners without creating
                // self-crossing projected quads as the sail fills with wind.
                let a = b-w-1, c = b-w, d = b-1
                let corners = (i+j)%2 == 0 ? [a,c,b,a,b,d] : [a,c,d,d,c,b]
                indices += sign > 0 ? corners : Array(corners.reversed())
                slots += Array(repeating:UInt32((j-1)/4%2),count:2)
            }
        }
        let raw = try MeshHandle.buildFromRaw(positions:points,faceCornerCounts:Array(repeating:3,count:slots.count),
                                              faceVertexIndices:indices,faceMaterialSlots:slots).get().mesh
        let mesh = try raw.setFaceAttributes(faceIDs:raw.faces.map(\.id),smooth:true).get().mesh
        let id = part(name,mesh,colors[0],.zero)
        scene.objects[id]?.kind = .mesh(.init(meshID:mesh.meshID,materialSlots:colors.map { $0 }))
        var settings = SolidSettings(gravity:[0,-1.32,0],wind:[0.41,0,5.28],groundY:nil,
                                     damping:0.46,stiffness:0.98,iterations:10,selfCollision:true,
                                     pinTopFraction:0,thickness:0.0015,seed:421)
        let vertices = mesh.vertices
        settings.pinnedVertexIDs = pins.map { vertices[$0].id }
        let solver = try SolidSolver(snapshot:scene,objectIDs:[id],mode:.cloth,settings:settings)
        let directory = path.appendingPathComponent(name)
        let timeline = try SimulationCache(directory:directory,diskQuotaBytes:64<<20)
        let bake = try timeline.bake(solver,through:frames,options:clock)
        guard bake.state.maxPinDrift <= 0.0001 else { throw Failure("Pinned sail moved") }
        print(name,bake.state.maxPinDrift,bake.statistics)
        return (id,solver,try SimulationCache(directory:directory,diskQuotaBytes:64<<20))
    }

    let clock = SimulationBakeOptions(fps:24,substeps:3)
    mutating func harbor(_ folder: URL, _ count: Int) throws {
        let chalk = finish("Chalk",[0.96,0.84,0.625],0,0.73)
        let signal = finish("Signal",[0.89,0.069,0.031],0,0.47)
        let navy = finish("Marine",[0.011,0.075,0.15],0.16,0.36)
        let oak = finish("Warm oak",[0.653,0.312,0.094],0.08,0.48)
        let water = finish("Lagoon",[0.014,0.254,0.341],0.29,0.17)
        let gold = finish("Lamp",[1,0.564,0.13],0.25,0.17)
        let sky = finish("Horizon",[0.273,0.651,0.817],0,0.69)
        let canvas = try sail("Main",-1,0.697,1.087,[signal,chalk],folder,count)
        let jib = try sail("Jib",1,0.614,0.943,[chalk,chalk],folder,count)
        disc("Mast",0.018,1.47,oak,[0,1.722,0])
        try shape("Finial",[0.045,0.045,0.045],gold,[0,2.469,0])
        box("Pennant",[0.224,0.094,0.016],signal,[-0.123,2.37,0],edge:0.007)
        box("Boom",[1.41,0.025,0.031],oak,[-0.053,1.184,0],edge:0.009)
        try shape("Hull",[0.887,0.221,0.293],navy,[0,0.891,0])
        try shape("Deck",[0.883,0.054,0.309],oak,[0,1.067,0])
        try shape("Waterline",[0.90,0.041,0.298],signal,[0,0.912,0])
        for i in -2...2 {
            let x = Double(i)*0.209
            let z = 0.293*sqrt(1-pow(x/0.887,2)-pow(0.083/0.221,2))
            disc("Porthole",0.039,0.015,chalk,[x,0.974,z+0.011],[90,0,0])
            disc("Glass",0.029,0.018,navy,[x,0.974,z+0.011],[90,0,0])
        }
        // Frame the water tank like a miniature maritime display.
        box("Plinth",[2.181,0.19,2.181],navy,[0,-0.024,0],edge:0.055)
        box("Inlay",[2.191,0.024,2.191],gold,[0,-0.018,0],edge:0.009)
        box("Table",[34,0.1,32],sky,[0,-0.171,0])
        box("Sky",[32,19,0.1],sky,[0,5,-4.1])
        for i in 0...2 {
            let c = [V(-1.92,2.2,-2.64),V(1.38,2.21,-2.4),V(-2.54,1.48,-2.61)][i]
            for j in -1...1 {
                let s = j == 0 ? 1.0 : 0.67
                try shape("Cloud",V(0.304,0.17,0.15)*s,chalk,c+V(0.276*Double(j),j == 0 ? 0 : -0.064,0))
            }
        }
        disc("Sun",0.372,0.065,gold,[0.733,2.31,-3.151],[90,0,0])
        let eye = V(1.824,2.83,6.76), target = V(0,1.123,0)
        let camera = add("Regatta",.camera(.init(projection:.perspective(focalLengthMM:54))),at:.zero,
                         transform:CameraMath.cameraWorldTransform(eye:eye,target:target))
        scene.renderSettings = .init(width:1440,height:1080,activeCameraID:camera)
        scene.environment = .init(backgroundColor:[0.53,0.785,0.96],ambientIntensity:0.26)
        scene.calibratedLighting = true
        for (name,at,watts,color) in [
            ("Key",V(-2.4,5.1,3.3),225.0,V(1,0.887,0.693)),
            ("Softbox",V(3.49,3.56,1.68),84.0,V(0.85,0.94,1)),
            ("Rim",V(-0.82,4.51,-1.25),96.0,V(1,0.78,0.48))] {
            add(name,.light(.init(kind:.area(width:1.45,height:1.55),color:color,intensity:watts)),at:.zero,
                transform:CameraMath.cameraWorldTransform(eye:at,target:target))
        }
        var liquid = FluidSettings.tank(resolution:28)
        liquid.colliderRadius = 0.074
        liquid.collider = (0...4).map { index in
            FluidSettings.ColliderKey(frame:index*18,center:[index%2 == 0 ? 0.207:0.793,0.439,0.778])
        }
        func center(_ frame: Int) -> V {
            liquid.origin + liquid.colliderCenter(at:Double(frame))*liquid.sideMeters
        }
        let radius = liquid.colliderRadius*liquid.sideMeters
        let buoy = part("Course marker",try oval(V(repeating:radius)),gold,center(0))
        let markers = (0...72).map { frame in
            Keyframe(tick:TimeClock.frameToTicks(frame:frame,fps:24),value:.vec3(center(frame)))
        }
        let clip = AnimationClip(name:"Current",fps:24,startFrame:0,endFrame:71,terminalKeyFrame:72,
            tracks:[.init(target:.objectTranslation(buoy),keyframes:markers)])
        scene.clips[clip.id] = clip
        scene.renderSettings.activeClipID = clip.id
        let sea = try FluidSimulation(settings:liquid)
        let path = folder.appendingPathComponent("Tide")
        let cache = try SimulationCache(directory:path,diskQuotaBytes:320<<20)
        let bake = try cache.bake(sea,through:count)
        print("Water",bake.statistics)
        let reopened = try SimulationCache(directory:path,diskQuotaBytes:320<<20)
        let waterID = part("Tide",try sea.initialState().surfaceMesh(),water,.zero)
        let original = folder.appendingPathComponent("Start.macpoly")
        _ = try PackageWriter().write(snapshot:scene,to:original)
        let recipe = SimulationDelivery(tracks: [
            .init(directory:"Main",options:clock,source:.solid(mode:.cloth,objects:[canvas.0],
                   settings:canvas.1.settings,bodies:[],keys:[])),
            .init(directory:"Jib",options:clock,source:.solid(mode:.cloth,objects:[jib.0],
                   settings:jib.1.settings,bodies:[],keys:[])),
            .init(directory:"Tide",source:.surface(object:waterID,settings:liquid,smooth:true))
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(recipe).write(to:folder.appendingPathComponent("cache.json"))
        var source = DeliveryShot(name:"Wind",start:1,end:count,clip:clip.id,movie:.mp4H264,transfer:.rec709)
        source.simulation = "cache.json"
        let plan = DeliveryPlan(package:"Start.macpoly",generation:"Harbor",width:960,height:720,shots:[source],
                                rate:try RationalRate(24),samples:4)
        try encoder.encode(plan).write(to:folder.appendingPathComponent("job.json"))
        let output = folder.appendingPathComponent("Regatta.macpoly")
        for index in Set([count,min(17,count)]) {
            try autoreleasepool {
                var shot = self
                shot.scene.clips.removeValue(forKey:clip.id)
                shot.scene.renderSettings.activeClipID = nil
                shot.scene.objects[buoy]?.transform.translation = center(index)
                for (object,solver,cache) in [canvas,jib] {
                    let state = try cache.read(solver,frame:index,options:clock)
                    guard let meshID = shot.scene.objects[object]?.kind.meshData?.meshID,
                          let mesh = shot.scene.meshes[meshID] else { throw Failure("Missing sail") }
                    shot.scene.meshes[meshID] = try mesh.rebuildingWithPositions(state.positions).get()
                    if index == count {
                        let ids = Set(solver.settings.pinnedVertexIDs)
                        var peak = 0.0
                        for (i,vertex) in mesh.vertices.enumerated() where ids.contains(vertex.id) {
                            peak = max(peak, simd_distance(state.positions[i],V(pgVec3d:vertex.position)))
                        }
                        guard peak < 0.0001 else { throw Failure("Pin moved on replay") }
                        print("Pin error",peak,"deflection",state.positions.map { abs($0.z) }.max() ?? 0)
                    }
                }
                let state = try reopened.read(sea,frame:index)
                let raw = try state.surfaceMesh()
                let surface = try raw.setFaceAttributes(faceIDs:raw.faces.map(\.id),smooth:true).get().mesh
                if let id = shot.scene.objects[waterID]?.kind.meshData?.meshID {
                    shot.scene.meshes.removeValue(forKey:id)
                    shot.scene.meshNames.removeValue(forKey:id)
                    shot.scene.meshes[surface.meshID] = surface
                    shot.scene.meshNames[surface.meshID] = "Tide"
                    shot.scene.objects[waterID]?.kind = .mesh(.init(meshID:surface.meshID,materialSlots:[water]))
                }
                if index == min(17,count) {
                    _ = try PackageWriter().write(snapshot:shot.scene,to:output)
                    let saved = try PackageReader().read(at:output).snapshot
                    guard saved.semanticHash() == shot.scene.semanticHash() else { throw Failure("Round trip changed the document") }
                }
            }
        }
    }
}

@main enum Author {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        guard let frames = Int(CommandLine.arguments[2]), (1...72).contains(frames),
              !FileManager.default.fileExists(atPath:root.path) else {
            throw Failure("Supply a fresh output directory and 1…72 frames.")
        }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var creator = Regatta()
        try creator.harbor(root,frames)
    }
}
