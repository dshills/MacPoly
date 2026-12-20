// Q13. Author an editable, deterministic forest and verify native file replay.
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyStorage

typealias V = SIMD3<Double>
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private struct Surface {
    var points: [V] = []
    var indices: [UInt32] = []
    var slots: [UInt32] = []
    mutating func tri(_ a: Int, _ b: Int, _ c: Int, _ material: UInt32) {
        indices += [UInt32(a), UInt32(b), UInt32(c)]
        slots.append(material)
    }
    mutating func quad(_ a: V, _ b: V, _ c: V, _ d: V, _ material: UInt32) {
        let i = points.count
        points += [a,b,c,d]
        tri(i,i+1,i+2,material)
        tri(i,i+2,i+3,material)
    }
    func mesh() throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 3, count: slots.count),
                                    faceVertexIndices: indices, faceMaterialSlots: slots).get().mesh
    }
}

private struct Autumn {
    var scene = DocumentSnapshot.makeEmpty(name: "Autumn Island")
    var state: UInt64 = 717
    mutating func random() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / 9007199254740992
    }
    mutating func paint(_ name: String, _ rgb: V, metal: Double = 0, rough: Double = 0.78,
                        glow: V = .zero) -> MaterialID {
        let m = MaterialResource(name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: metal,
                                 roughnessFactor: rough, emissiveFactor: glow, doubleSided: true)
        scene.materials[m.id] = m
        return m.id
    }

    @discardableResult
    mutating func add(_ name: String, _ kind: ObjectKind, _ transform: Transform) -> ObjectID {
        let root = scene.rootCollectionID
        let id = ObjectID()
        scene.objects[id] = SceneObject(id: id, name: name, collectionID: root,
            childOrder: scene.objectOrder.count, transform: transform, kind: kind)
        scene.collections[root]?.objectIDs.append(id)
        scene.objectOrder.append(id)
        return id
    }

    @discardableResult
    mutating func part(_ name: String, _ mesh: MeshHandle, _ palette: [MaterialID],
                       at p: V = .zero, angles: V = .zero, graph: GeometryNodeGraph? = nil) -> ObjectID {
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: palette, geometryGraph: graph)
        return add(name, .mesh(data), Transform(translation: p, rotation: .fromEulerXYZDegrees(angles)))
    }

    mutating func box(_ name: String, _ size: V, _ material: MaterialID, _ p: V, _ angles: V = .zero) {
        part(name, .cube(size: size), [material], at: p, angles: angles)
    }

    // Material slot 1 marks the woodland. No points on the beach, cliffs or cabin clearing.
    func forest() throws -> GeometryNodeGraph {
        var graph = GeometryNodeGraph.makeForestPreset(seed: 947, count: 860)
        var growth = GeometryFieldProgram.growingForest(seed: 947, coverage: 0.97, density: 0.98)
        growth.nodes += [
            .init("ground", .materialIndex), .init("woodland", .constant, value: .int(1)),
            .init("habitat", .equal, inputs: ["a": "ground", "b": "woodland"]),
            .init("scatter", .and, inputs: ["a": "habitat", "b": "keep"])
        ]
        growth.outputs["selection"] = "scatter"
        growth.outputs.removeValue(forKey: "color")
        growth.sockets.removeAll { ["low", "high"].contains($0.id) }
        growth.nodes.removeAll { ["low", "high", "tint"].contains($0.id) }

        // Individual tints are evaluated against stable point IDs, before instancing.
        var leaves = GeometryFieldProgram.scatter(seed: 379, coverage: 1)
        try leaves.editSocket(id: "low", label: "Vermilion", value: .color(SIMD4(0.68, 0.024, 0.006, 1)))
        try leaves.editSocket(id: "high", label: "Gold", value: .color(SIMD4(1, 0.76, 0.045, 1)))
        leaves.nodes += [
            .init("evergreen", .constant, value: .color(SIMD4(0.02, 0.14, 0.096, 1))),
            .init("threshold", .constant, value: .float(0.17)),
            .init("fir", .lessThan, inputs: ["a": "noise", "b": "threshold"]),
            .init("richer", .multiply, inputs: ["a": "noise", "b": "noise"]),
            .init("foliage", .select, inputs: ["condition": "fir", "a": "evergreen", "b": "tint"])
        ]
        leaves.nodes[leaves.nodes.firstIndex { $0.id == "tint" }!].inputs["factor"] = "richer"
        leaves.outputs["color"] = "foliage"
        for i in graph.nodes.indices {
            switch graph.nodes[i].kind {
            case .distributePointsOnFaces: graph.nodes[i].fields = growth
            case .instanceOnPoints:
                graph.nodes[i].fields = leaves
                graph.nodes[i].parameters["minScale"] = .float(1.35)
                graph.nodes[i].parameters["maxScale"] = .float(3.55)
                graph.nodes[i].parameters["alignNormal"] = .bool(false)
            case .primitiveCone:
                graph.nodes[i].parameters["segments"] = .int(7)
                graph.nodes[i].parameters["radius"] = .float(0.43)
            default: break
            }
        }
        // Stagger two crowns to break the silhouette of each tree.
        let trunk = graph.nodes.first { $0.name == "Trunk origin" }!
        let crown = graph.nodes.first { $0.name == "Crown height" }!
        let tree = graph.nodes.first { $0.name == "Tree" }!
        let bark = GeometryNode(name: "Bark", kind: .setMaterial, canvasPosition: SIMD2(535,240),
                                parameters: ["materialSlot": .int(4)])
        let upper = GeometryNode(name: "Leader", kind: .transform, canvasPosition: SIMD2(535,660),
            parameters: ["scale": .vec3(V(0.76,0.8,0.76)), "translation": .vec3(V(0,0.72,0))])
        let canopy = GeometryNode(name: "Boughs", kind: .joinGeometry, canvasPosition: SIMD2(790,515))
        graph.links.removeAll { $0.toNodeID == tree.id }
        for (a,b,input) in [(trunk,bark,"Geometry"), (crown,upper,"Geometry"), (crown,canopy,"GeometryA"),
                           (upper,canopy,"GeometryB"), (bark,tree,"GeometryA"), (canopy,tree,"GeometryB")] {
            graph.links.append(NodeLink(fromNodeID: a.id, fromSocket: "Geometry", toNodeID: b.id, toSocket: input))
        }
        for i in graph.nodes.indices where graph.nodes[i].canvasPosition.x > 560 {
            graph.nodes[i].canvasPosition.x += 480
        }
        graph.nodes += [bark, upper, canopy]
        try graph.validateForEvaluation()
        return graph
    }

    func coastline(_ a: Double, _ r: Double) -> V {
        let f = r * (1 + 0.075 * cos(3*a) - 0.06 * sin(5*a) + 0.02 * sin(11*a))
        let x = -3 + 29 * f * cos(a), z = -2 + 21 * f * sin(a)
        let hill = 5.6 * exp(-pow((x+12)/12, 2) - pow((z+5)/11, 2))
        let folds = 0.32 * sin(0.8*x) * cos(0.41*z) + 0.27 * sin(0.43*x + 0.6*z)
        let clear = min(1, max(0, (hypot(x-8,z-10)-5) / 4))
        let y = (1.45 + clear * (hill + folds)) * min(1, (1-r)*5) - 0.32
        return V(x,y,z)
    }

    mutating func island() throws -> ObjectID {
        let neutral = paint("Foliage field", V(0.93,0.92,0.93))
        let floor = paint("Moss", V(0.095,0.14,0.045))
        let brush = paint("Dry meadow", V(0.53,0.25,0.056))
        let shore = paint("Granite strand", V(0.34,0.28,0.23))
        let bark = paint("Bark", V(0.10,0.049,0.015))
        var land = Surface()
        let rays = 84, rings = 20
        land.points = [coastline(0,0)]
        for i in 1...rings {
            let base = land.points.count
            for j in 0..<rays {
                let a = Double(j) * 2 * .pi / Double(rays)
                land.points.append(coastline(a, Double(i)/Double(rings)))
            }
            for j in 0..<rays {
                let a = base + j, b = base + (j+1)%rays
                let p = (land.points[a]+land.points[b]) * 0.5
                let clear = hypot(p.x-8,p.z-10) < 7 || (p.z > 9 && abs(p.x-8) < 6)
                let slot: UInt32 = i > 18 ? 3 : (clear || i > 17 ? 2 : 1)
                if i == 1 { land.tri(0,b,a,slot) }
                else {
                    land.tri(a-rays,b,a,slot)
                    land.tri(a-rays,b-rays,b,slot)
                }
            }
        }
        return part("Autumn Island", try land.mesh(), [neutral,floor,brush,shore,bark], graph: try forest())
    }

    mutating func lodge() throws {
        let wood = paint("Cedar", V(0.35,0.087,0.024))
        let trim = paint("Charred beams", V(0.034,0.018,0.021))
        let roof = paint("Oxide red", V(0.62,0.035,0.011), metal: 0.15, rough: 0.42)
        let stone = paint("River stone", V(0.185,0.147,0.134))
        let glass = paint("Lamplight", V(0.72,0.35,0.08), glow: V(2.6,1.07,0.14))
        let deck = paint("Weathered pier", V(0.39,0.22,0.115))
        let cream = paint("Birch trim", V(0.9,0.68,0.35))
        box("Foundation", V(6.6,1.62,4.7),stone,V(8,0.6,9))
        box("Lakeside lodge", V(6.35,2.7,4.55),wood,V(8,2.72,9))
        for i in 0..<10 {
            box("Siding",V(6.4,0.04,0.08),trim,V(8,1.48+Double(i)*0.26,11.285))
        }
        var gables = Surface()
        for z in [6.72,11.28] {
            let i = gables.points.count
            gables.points += [V(4.82,4,z),V(11.18,4,z),V(8,6.08,z)]
            gables.tri(i,i+1,i+2,0)
        }
        part("Gables", try gables.mesh(), [wood])
        for s in [-1.0,1] {
            box("Seamed roof", V(4.61,0.21,5.77),roof,V(8+1.89*s,4.93,9),V(0,0,-33*s))
            box("Fascia", V(4.61,0.24,0.11),cream,V(8+1.89*s,4.93,11.89),V(0,0,-33*s))
            box("Porch post", V(0.17,2.5,0.17),trim,V(8+3.09*s,2.61,11.84))
            let x = 8+1.94*s
            box("Window frame", V(1.51,1.5,0.13),cream,V(x,2.75,11.37))
            for dx in [-0.332,0.332] {
                for dy in [-0.331,0.331] {
                    box("Lit pane",V(0.575,0.575,0.055),glass,V(x+dx,2.75+dy,11.46))
                }
            }
        }
        box("Front door", V(1.04,2.15,0.17),trim,V(8,2.49,11.38))
        box("Door light", V(0.60,0.89,0.05),glass,V(8,2.94,11.49))
        box("Loft", V(0.82,0.77,0.09),glass,V(8,4.77,11.32))
        box("Chimney", V(0.83,2.23,0.79),stone,V(9.96,5.57,8.7))
        box("Chimney pot", V(1,0.18,1),trim,V(9.96,6.75,8.7))
        box("Porch", V(7.26,0.3,1.86),deck,V(8,1.27,11.77))
        for i in 0..<6 {
            box("Steps", V(2.56,0.22,0.38),deck,V(8,1.17-0.15*Double(i),12.79+0.37*Double(i)))
        }
        box("Jetty", V(2.08,0.23,13),deck,V(8,0.41,21.34))
        box("Landing", V(6,0.23,2.12),deck,V(8,0.41,28.895))
        for z in [16.0,19.85,23.70,27.55,29.80] {
            for s in [-1.0,1] {
                let x = 8+s*(z >= 27 ? 2.85 : 0.9)
                part("Pile",.cylinder(radius: 0.135,height: 1.7,segments: 7),[trim],at: V(x,0.09,z))
                part("Pile cap",.cylinder(radius: 0.146,height: 0.13,segments: 7),[cream],at: V(x,0.93,z))
            }
        }
        // A clinker-built dinghy alongside the pier.
        var boat = Surface()
        for s in [1.0,-1.0] {
            let xs = [0.0,0.69,0.78,0.59,0.05]
            for i in 0..<4 {
                let z = 22.0 + Double(i)*1.45
                boat.quad(V(10.3+xs[i]*s,0.63,z), V(10.3+xs[i+1]*s,0.56,z+1.45),
                          V(10.3+xs[i+1]*0.6*s,-0.03,z+1.45), V(10.3+xs[i]*0.6*s,-0.03,z),0)
            }
        }
        part("Skiff", try boat.mesh(), [roof])
        for z in [23.6,25.03,26.21] { box("Seat",V(1.18,0.08,0.43),cream,V(10.3,0.49,z)) }
    }

    mutating func backdrop() throws {
        let water = paint("Lake", V(0.009,0.097,0.145), metal: 0.34, rough: 0.14)
        let pale = paint("Wavelets", V(0.101,0.32,0.39), metal: 0.36, rough: 0.23)
        part("Lake",.plane(width: 310, depth: 310, segX: 1, segZ: 1),[water])
        var glints = Surface()
        for _ in 0..<365 {
            let p = V(random()*104-52, 0.014+random()*0.015, random()*91-52)
            let x = V(0.24 + random()*1.4,0,0), z = V(0,0,0.022 + random()*0.06)
            glints.quad(p-x,p+z,p+x,p-z,0)
        }
        part("Breeze", try glints.mesh(), [pale])
        let snow = paint("First snow", V(0.78,0.83,0.9))
        let granite = paint("North face",V(0.196,0.292,0.404))
        let haze = paint("High haze",V(0.34,0.48,0.61))
        let near = paint("Blue spruce",V(0.041,0.113,0.153))
        let distant = paint("Distant pines",V(0.075,0.186,0.22))
        for (layer, depth) in [118.0,86,56,36].enumerated() {
            var ridges = Surface()
            let cols = 87
            for i in 0..<cols {
                let x = Double(i-43) * 2.4
                let peak = max(0, 1 - abs(x+29)/27) + 0.87 * max(0, 1 - abs(x-44)/29)
                let extra = max(0, 1 - abs(x-3)/18)
                let height = [12 + peak*16 + extra*9, 7 + peak*12 + extra*3,
                              2.1 + 7*abs(sin(x*0.061)), 0.18 + 0.081*abs(x)][layer]
                let y = height + random() * [3.1,3.5,1.5,0.47][layer]
                let z = -depth + random()*5 + (layer == 3 ? 0.22*abs(x) : 0)
                for j in 0...5 {
                    let f = Double(j)/5
                    ridges.points.append(V(x,(y+1)*f-1,z+(1-f)*(12+4*random())))
                    if i == 0 || j == 0 { continue }
                    let k = ridges.points.count-1
                    let slot: UInt32 = layer >= 2 ? UInt32(5-layer) : UInt32(layer)
                    let cap = layer <= 1 && y*f > 18.7 + 1.7*sin(x)
                    ridges.tri(k-7,k-1,k,cap && j == 5 ? 4 : slot)
                    ridges.tri(k-7,k,k-6,cap ? 4 : slot)
                }
            }
            part("Ridge \(layer+1)",try ridges.mesh(),[haze, granite, near, distant, snow])
        }
        let stone = paint("Shale", V(0.093,0.102,0.119))
        let slate = paint("Gneiss", V(0.22,0.198,0.18))
        var rocks = Surface()
        for i in 0..<126 {
            let a = random()*2*Double.pi
            let p = coastline(a,0.89+0.135*random())
            if p.x > 4 && p.x < 12 && p.z > 9 { continue }
            let r = 0.17+0.97*random()
            let k = rocks.points.count
            rocks.points.append(p+V(0.1*r,0.51*r,0))
            for j in 0..<6 {
                let b = Double(j)*Double.pi/3
                rocks.points.append(p + V(r*cos(b),-0.35*r,r*0.73*sin(b)))
            }
            for j in 0..<6 { rocks.tri(k,k+1+(j+1)%6,k+1+j,UInt32(i%2)) }
        }
        part("Shore scree", try rocks.mesh(), [stone,slate])
    }

    mutating func authorAndCheck(_ url: URL) throws {
        let host = try island()
        try lodge()
        try backdrop()
        scene.environment = EnvironmentSettings(backgroundColor: V(0.69,0.805,0.99), exposureStops: -0.35,
                                                ambientIntensity: 0.51)
        let camera = add("From the lake", .camera(.init(projection: .perspective(focalLengthMM: 42))),
                         CameraMath.cameraWorldTransform(eye: V(0,24,90),target: V(0,5,0)))
        scene.renderSettings = .init(width: 1600, height: 1000, activeCameraID: camera)
        let sun = LightData(kind: .directional, color: V(1,0.78,0.53), intensity: 4.2)
        add("October sun", .light(sun), CameraMath.cameraWorldTransform(eye: V(-54,42,35),target: .zero))
        let first = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
        guard !first.hasBlockingErrors, let trees = first.instanceBatches.first?.placements, trees.count > 700,
              Set(trees.map(\.stableID)).count == trees.count, Set(trees.map(\.color)).count > 200 else {
            throw Failure("Invalid forest (\(first.instanceBatches.first?.placements.count ?? 0) trees) \(first.diagnostics.prefix(8))")
        }
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let restored = try PackageReader().read(at: url).snapshot
        guard !restored.isReadOnly, restored.objects[host]?.kind.meshData?.geometryGraph ==
                scene.objects[host]?.kind.meshData?.geometryGraph else { throw Failure("Forest graph changed on reopen") }
        let replay = SceneEvaluator(mode: .reference).evaluate(snapshot: restored, frame: 0, quality: .full)
        guard !replay.hasBlockingErrors, let other = replay.instanceBatches.first?.placements, trees.count == other.count,
              zip(trees,other).allSatisfy({ a,b in
                  a.stableID == b.stableID && a.color == b.color && a.localMatrix == b.localMatrix
              }) else { throw Failure("Clean solve differs on reopen") }
        print("PASS \(restored.objects.count) objects, \(trees.count) trees, \(Set(trees.map(\.color)).count) tints")
    }
}

@main private enum Forest {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Failure("Usage: forest output.macpoly") }
            let url = URL(fileURLWithPath: CommandLine.arguments[1])
            guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure("Choose a new output path") }
            var island = Autumn()
            try island.authorAndCheck(url)
        } catch {
            FileHandle.standardError.write(Data("Q13 failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
