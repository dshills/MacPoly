// Q17 / Q18. Shape an editable four-level character and comb ten thousand surface guides.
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

struct Hazel {
    var scene = DocumentSnapshot.makeEmpty(name: "Hazel")
    let head = ObjectID()
    let coat = ObjectID()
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

    mutating func sculpt(_ clay: MaterialID) throws {
        let raw = try ParametricMeshGenerators.roundedBox(width:2,height:2,depth:2,bevelRadius:0.88,segments:2)
        let positions = raw.vertices.map { vert -> V in
            let v = simd_normalize(V(pgVec3d:vert.position))
            let snout = max(0, v.z) * exp(-4.2*v.x*v.x - 6*(v.y+0.09)*(v.y+0.09))
            return V(v.x*(1.11-0.11*v.y), v.y*0.99, v.z*0.80 + snout*0.32)
        }
        let base = try raw.rebuildingWithPositions(positions).get()
        let cage = try base.setEdgeFlags(edgeIDs: [base.edges[0].id], setFlags: UInt32(PG_EDGE_SEAM.rawValue), clearFlags: 0).get().mesh
        part("Hazel • four-level face",cage,clay,V(0,1.57,0.74),id:head)
        var sculpt = try MultiresSculpt(cage:cage,levels:4)
        let point = V(0.53,0.17,0.7)
        let sample = SculptSample(position:point,normal:V(0,0,1),pressure:0.75,tilt:SIMD2(0.12,0.2))
        let socket = MultiresBrush(kind:.draw,radius:0.285,strength:0.36,symmetryX:true,invert:true)
        sculpt = try sculpt.savingBrush(socket,name:"Paired sockets",cage:cage)
        sculpt = try sculpt.applying(socket,samples:[sample],cage:cage)
        sculpt = try sculpt.applying(.init(kind:.mask,radius:0.245,strength:0.85,symmetryX:true),
                                      samples:[sample],cage:cage)
        guard let count = sculpt.current?.patches.count, count > 0 else { throw Failure("Empty stroke") }
        let lower = try sculpt.switching(to:1,cage:cage)
        let delta = V(0,0.026,0)
        let revised = try cage.rebuildingWithPositions(cage.vertices.map { V(pgVec3d:$0.position)+delta }).get()
        let restored = try lower.switching(to:4,cage:revised)
        var maxError = 0.0
        for (a,b) in zip(sculpt.activeMesh.vertices,restored.activeMesh.vertices) {
            maxError = max(maxError,simd_distance(V(pgVec3d:a.position)+delta,V(pgVec3d:b.position)))
        }
        guard restored.activeMesh.faceCount == cage.faceCount*256, maxError < 1e-6 else {
            throw Failure("Level restoration drift \(maxError)")
        }
        let projected = try sculpt.reprojected(from:cage,to:cage,tolerance:0.0002)
        guard projected.activeMesh.faceCount == restored.activeMesh.faceCount else { throw Failure("Reprojection failed") }
        scene.meshes[cage.meshID] = revised
        scene.sculpts[cage.meshID] = restored
        print("Four levels, \(count) sparse entries, cage translation error \(maxError) m")
    }

    mutating func groom(_ dark: MaterialID, _ gold: MaterialID) throws {
        let surface = try oval(V(1.34,1.30,1.24),rings:27)
        let original = try GroomResource.bind(to:surface,count:10_000,length:0.235,radius:0.023,segments:3,
                                             materialSlot:1,seed:421)
        let combed = try original.applying(.init(kind:.comb,radius:3.5,strength:0.84),samples:[
            .init(position:V(0,0.8,0.4),normal:V(0,1,0),pressure:0.78,delta:V(0.02,0.04,-0.19))
        ],on:surface)
        let scale = V(1.012,0.98,1.026)
        let moved = try surface.rebuildingWithPositions(surface.vertices.map { V(pgVec3d:$0.position)*scale }).get()
        let strands = try combed.deformed(on:moved,includeChildren:false)
        var drift = 0.0
        for (guide,strand) in zip(original.guides,strands) {
            guard guide.id == strand.guideID else { throw Failure("Guide identity changed") }
            drift = max(drift,simd_distance(guide.root.restPoint*scale,strand.points[0]))
        }
        guard strands.count == 10_000, drift <= 0.0001 else { throw Failure("Bad guide count or root drift") }
        part("Hazel • coat",moved,dark,V(0,1.46,-0.29),id:coat)
        scene.objects[coat]?.kind = .mesh(.init(meshID:moved.meshID,materialSlots:[dark,gold]))
        scene.grooms[coat] = combed
        print("\(strands.count) guides, maximum root drift \(drift) m")
    }
    mutating func character() throws {
        let chestnut = finish("Chestnut",V(0.19,0.052,0.027),0,0.62)
        let sienna = finish("Toasted tips",V(0.46,0.143,0.044),0.02,0.53)
        let cream = finish("Custard",V(0.95,0.57,0.305),0,0.72)
        let pink = finish("Blush",V(0.92,0.26,0.142),0,0.68)
        let cocoa = finish("Paws",V(0.32,0.098,0.047),0,0.6)
        let ink = finish("Licorice",V(0.017,0.009,0.016),0.15,0.15)
        let snow = finish("Porcelain",V(0.99,0.95,0.89),0,0.28)
        let silk = finish("Peacock",V(0.012,0.25,0.23),0.1,0.39)
        let gold = finish("Golden thread",V(0.98,0.53,0.081),0.22,0.41)
        try groom(chestnut,sienna)
        try sculpt(cream)
        for side in [-1.0,1.0] {
            let x = side*0.52
            try shape("Glass eye",V(0.136,0.161,0.092),ink,V(x,1.75,1.479))
            try shape("Catchlight",V(repeating:0.037),snow,V(x-0.04,1.81,1.561),rings:10)
            try shape("Spark",V(repeating:0.015),snow,V(x+0.037,1.715,1.567),rings:8)
            try shape("Apple cheeks",V(0.144,0.069,0.041),pink,V(side*0.685,1.52,1.36),V(0,side*39,0))
            try shape("Ear",V(0.309,0.33,0.185),cocoa,V(side*0.88,2.294,0.826),V(-12,side*22,-side*22))
            try shape("Inner ear",V(0.202,0.22,0.062),pink,V(side*0.946,2.344,0.978),V(-12,side*22,-side*22))
            try shape("Brows",V(0.109,0.029,0.028),chestnut,V(x,2.013,1.336),V(0,side*27,-side*14))
            try shape("Slipper",V(0.355,0.195,0.483),cocoa,V(side*0.64,0.188,0.416),V(0,side*12,0))
            for k in -1...1 {
                try shape("Toe",V(0.067,0.059,0.056),cream,V(side*0.70+Double(k)*0.131,0.163,0.862-Double(k*k)*0.025),rings:8)
            }
            try shape("Paw",V(0.222,0.339,0.226),cocoa,V(side*1.006,0.81,0.817),V(-13,0,-side*24))
            for k in 0..<3 {
                try shape("Freckle",V(repeating:0.018),cocoa,V(side*(0.236+Double(k)*0.058),
                    1.454+Double(k%2)*0.049,1.663-Double(k)*0.046),rings:7)
            }
        }
        try shape("Snout",V(0.196,0.136,0.126),ink,V(0,1.55,1.805))
        try shape("Nose shine",V(0.047,0.016,0.015),snow,V(-0.048,1.609,1.917),V(-18,0,11))
        for side in [-1.0,1.0] {
            try shape("Smile",V(0.081,0.019,0.017),chestnut,V(side*0.069,1.331,1.71),V(0,side*11,side*16))
        }
        try shape("Kerchief",V(1.126,0.197,0.949),silk,V(0,0.797,0.481))
        try shape("Knotted end",V(0.193,0.39,0.108),silk,V(0.587,0.573,1.244),V(8,10,24))
        try shape("Stitch",V(0.18,0.043,0.102),gold,V(0.683,0.362,1.238),V(8,10,24))
        try shape("Knot",V(0.213,0.174,0.154),silk,V(0.442,0.804,1.348))
    }
    mutating func glade() throws {
        let moss = finish("Moss",V(0.22,0.37,0.115),0,0.84)
        let green = finish("Fern",V(0.055,0.228,0.121),0,0.67)
        let sour = finish("Chartreuse",V(0.56,0.63,0.101),0,0.61)
        let ivory = finish("Mushroom stem",V(0.95,0.795,0.583),0,0.65)
        let tomato = finish("Poppy",V(0.73,0.037,0.018),0.03,0.35)
        let amber = finish("Marigold",V(0.92,0.392,0.031),0.09,0.41)
        let studio = finish("Haze",V(0.349,0.611,0.598),0,0.88)
        let bark = finish("Toffee",V(0.31,0.133,0.081),0.06,0.55)
        let log = MeshHandle.cylinder(radius:2.85,height:0.22,segments:128)
        part("Woodland",log,bark,V(0,-0.18,0))
        try shape("Hill",V(2.796,0.115,2.796),moss,V(0,-0.07,0),rings:42)
        part("Daylight",try ParametricMeshGenerators.studioCyclorama(width:40,depth:32,height:20,curveRadius:4),
             studio,V(0,-0.29,0))
        for (i,p) in [V(-1.91,0,0.18),V(-1.69,0,0.91),V(1.88,0,-0.49),V(2.12,0,0.13)].enumerated() {
            let h = [1.13,0.64,0.84,0.53][i]
            try shape("Stem",V(0.16,0.47,0.16)*h,ivory,p+V(0,0.40*h,0))
            try shape("Cap",V(0.455,0.33,0.455)*h,i<2 ? tomato : amber,p+V(0,0.838*h,0))
            try shape("Ring",V(0.364,0.077,0.364)*h,ivory,p+V(0,0.658*h,0))
            for k in 0..<9 {
                let angle = Double(k)*2*Double.pi/9
                let elev = k%2 == 0 ? 0.32 : 0.68
                let delta = V(0.45*cos(elev)*sin(angle),0.837+0.33*sin(elev),0.45*cos(elev)*cos(angle))
                let r = (k%2==0 ? 0.043:0.072)*h
                try shape("Spot",V(r,r,r),ivory,p+delta*h,rings:7)
            }
            try shape("Spot",V(0.085,0.035,0.085)*h,ivory,p+V(0,1.165*h,0),rings:8)
        }
        for k in 0..<14 {
            let a = 2*Double.pi*Double(k)/14
            let center = V(sin(a)*2.42,-0.01,cos(a)*2.39)
            if center.z>2.2 || (center.x < -1.9 && center.z > 0) { continue }
            let length = (0.205+0.07*cos(8.7*a))*(center.z>1 ? 0.69 : 1.32)
            for j in -1...1 {
                let theta = 0.61*Double(j) + 0.19*sin(a*7)
                let scale = length*(j == 0 ? 1.15 : 0.875)
                let q = V(-sin(theta)*scale,cos(theta)*scale,0.05*Double(j))
                try shape("Leaf",V(0.094,scale*1.14,0.048),j==0 ? green : sour,center+q,
                          V(8,0,theta*180/Double.pi),rings:10)
            }
        }
        for (i,p) in [V(-1.26,0.24,1.51),V(1.44,0.32,1.27),V(1.78,0.21,1.09)].enumerated() {
            let r = i == 2 ? 0.069 : 0.093
            try shape("Stem",V(0.019,p.y*0.5,0.019),green,V(p.x,p.y*0.5,p.z),rings:8)
            for k in 0..<7 {
                let a = Double(k)*2*Double.pi/7
                let center = p + V(-sin(a),cos(a),0)*r
                try shape("Daisy",V(r*0.53,r*0.905,r*0.37),ivory,center,V(-12,0,a*180/Double.pi),rings:8)
            }
            try shape("Pollen",V(r*0.72,r*0.72,r*0.65),amber,p+V(0,0,0.013),rings:9)
        }
        let eye = V(3.54,3.05,10.24), target = V(0,1.135,0.0)
        let cam = add("Morning",.camera(.init(projection:.perspective(focalLengthMM:51))),
                      at:.zero,transform:CameraMath.cameraWorldTransform(eye:eye,target:target))
        scene.renderSettings = .init(width:1600,height:1100,activeCameraID:cam)
        scene.environment = .init(backgroundColor: V(0.87,0.95,1.0),exposureStops:-0.32,ambientIntensity:0.46)
        add("Sunrise",.light(.init(kind:.directional,color:V(1,0.846,0.66),intensity:3.34)),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:V(-3,5,4),target:.zero))
        add("Rim",.light(.init(kind:.directional,color:V(1,0.58,0.29),intensity:2.66)),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:V(4,3,-5),target:.zero))
    }

    mutating func run(_ url: URL) throws {
        try character()
        try glade()
        let pedestal = add("Turntable",.empty,at:.zero)
        for id in scene.objectOrder {
            if let obj = scene.objects[id], obj.kind.meshData != nil && obj.name != "Daylight" {
                scene.objects[id]?.parentID = pedestal
            }
        }
        let keys = (0...4).map { index -> Keyframe in
            let q = Quatd(axis:V(0,1,0),angleDegrees:90*Double(index))
            return .init(tick:TimeClock.frameToTicks(frame:24*index,fps:24),value:.quat(q))
        }
        let track = AnimationTrack(target:.objectRotation(pedestal),keyframes:keys)
        let clip = AnimationClip(name:"Turntable",fps:24,startFrame:0,endFrame:95,terminalKeyFrame:96,tracks:[track])
        scene.clips[clip.id] = clip
        scene.renderSettings.activeClipID = clip.id
        _ = try PackageWriter().write(snapshot:scene,to:url)
        let saved = try PackageReader().read(at:url).snapshot
        guard saved.sculpts == scene.sculpts, saved.grooms == scene.grooms else { throw Failure("Package mismatch") }
        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot:saved,clipID:clip.id,frame:0,quality:.full)
        guard !packet.hasBlockingErrors, packet.stats.placementCount > 0 else {
            throw Failure("Groom missing or invalid. \(packet.diagnostics.prefix(3))")
        }
        let other = evaluator.evaluate(snapshot:saved,clipID:clip.id,frame:48,quality:.full)
        guard !other.hasBlockingErrors, other.stats.meshEvaluations == 0,
              let a = packet.worldMatrices[head], let b = other.worldMatrices[head],
              simd_distance(a.transformPoint(.zero), b.transformPoint(.zero)) > 1.4,
              other.instanceBatches.first?.prototype.contentKey == packet.instanceBatches.first?.prototype.contentKey else {
            throw Failure("Moving the turntable recomputed or lost the coat")
        }
        print("PASS \(saved.objectOrder.count) objects, \(packet.stats.visibleTriangleCount) triangles")
    }
}

@main enum Author {
    static func main() {
        do {
            var hazel = Hazel()
            try hazel.run(URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true))
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }
}
