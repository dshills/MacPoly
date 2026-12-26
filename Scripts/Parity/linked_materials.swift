// Build through linked_materials.py. The baseline has independent copies, the candidate shares Color.
import Foundation
import PolyCore
import PolyStorage
import PolyEvaluation

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var doc = DocumentSnapshot.makeEmpty(name: "Stone and metal")
doc.realisticSurfaces = true
func put(_ obj: SceneObject) {
    doc.objectOrder.append(obj.id)
    doc.collections[doc.rootCollectionID]!.objectIDs.append(obj.id)
    doc.objects[obj.id] = obj
}
func place(_ mesh: MeshHandle, _ mat: MaterialResource, at p: SIMD3<Double>) {
    doc.meshes[mesh.meshID] = mesh
    doc.materials[mat.id] = mat
    put(SceneObject(name: mat.name, collectionID: doc.rootCollectionID, transform: .init(translation: p, rotation: .fromEulerXYZDegrees([0,160,0])),
                    kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [mat.id]))))
}
func light(_ name: String, _ eye: SIMD3<Double>, _ size: SIMD2<Double>, _ color: SIMD3<Double>, _ brightness: Double) {
    put(SceneObject(name: name, collectionID: doc.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: eye, target: [0, 1, 0]),
                    kind: .light(.init(kind: .area(width: size.x, height: size.y), color: color, intensity: brightness))))
}
func apply(_ command: DocumentCommand) throws {
    doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
}
func recolor(_ graph: inout ShaderNodeGraph, jade: Bool) {
    let i = graph.nodes.firstIndex { $0.kind == .colorRamp }!
    graph.nodes[i].parameters["colorA"] = .color(jade ? [0.005,0.07,0.065,1] : [0.16,0.022,0.021,1])
    graph.nodes[i].parameters["colorB"] = .color(jade ? [0.14,0.75,0.53,1] : [1,0.45,0.13,1])
}
func write(_ name: String) throws {
    let url = destination.appendingPathComponent(name + ".macpoly")
    _ = try PackageWriter().write(snapshot: doc, to: url)
    let loaded = try PackageReader().read(at: url).snapshot
    precondition(!loaded.isReadOnly && doc.semanticHash() == loaded.semanticHash())
    doc = loaded
}

func main() throws {
    let camera = SceneObject(name: "Camera", collectionID: doc.rootCollectionID,
                             transform: CameraMath.cameraWorldTransform(eye: [0, 2.9, 12], target: [0, 1.15, 0]),
                             kind: .camera(.init(projection: .perspective(focalLengthMM: 58))))
    put(camera)
    doc.renderSettings.activeCameraID = camera.id
    doc.environment.ambientIntensity = 0.08
    light("Key", [-3,5,3], [3.2,2.1], [1,0.91,0.80], 18)
    light("Bounce", [4,2,2], [1.4,3], [0.62,0.8,1], 10)
    light("Rim", [1,4,-3], [5,0.7], [0.98,0.88,0.7], 32)
    let slate = MaterialResource(name: "Slate", baseColorFactor: [0.03,0.045,0.065,1], roughnessFactor: 0.35)
    let gold = MaterialResource(name: "Brass", baseColorFactor: [0.61,0.33,0.1,1], metallicFactor: 0.91, roughnessFactor: 0.26)
    place(.cube(size:[40,0.2,40]), slate, at:[0,-0.1,0])
    place(.cube(size:[40,20,2]), slate, at:[0,5,-6])
    var ids = [MaterialID]()
    for i in 0..<3 {
        let material = MaterialResource(name: ["Matte", "Satin", "Lustre"][i])
        let x = Double(i - 1) * 2.3
        let h = i == 1 ? 0.38 : 0.14
        place(.cylinder(radius: 0.94, height: h, segments: 128), slate, at:[x,h/2,0])
        place(.cylinder(radius: 0.945, height: 0.025, segments: 128), gold, at:[x,h-0.03,0])
        place(.uvSphere(radius: 0.94, segments: 144, rings: 96), material, at:[x,h+0.94,0])
        var graph = ShaderNodeGraph.makePreset("marble")
        let surf = graph.nodes.firstIndex { $0.kind == .principledOutput }!
        graph.nodes[surf].parameters["metallic"] = .float([0,0.22,0.87][i])
        graph.nodes[surf].parameters["roughness"] = .float([0.78,0.33,0.13][i])
        graph.nodes[graph.nodes.firstIndex { $0.kind == .waveTexture }!].parameters["scale"] = .float(6.0)
        graph.maps = .init(resolution: 256)
        recolor(&graph, jade: false)
        try apply(MaterialNodeBaker.bake(graph, for: material.id, in: doc).command())
        ids.append(material.id)
    }
    #if LINKED
    for id in ids.dropFirst() {
        try apply(MaterialNodeBaker.linkColor(from: ids[0], to: id, in: doc))
    }
    #endif
    try write("Amber")
    let before = ids.map { doc.materials[$0]!.baseColorTexture!.imageID }
    func elapsed(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }
    func median(_ samples: [Double]) -> Double {
        let ordered = samples.sorted()
        return (ordered[4] + ordered[5]) * 0.5
    }
    var times = [Double](), graphTimes = [Double]()
    for i in 0..<11 {
        #if LINKED
        let changed = [ids[i % ids.count]]
        #else
        let changed = ids
        #endif
        // Inspect only the graph changes first. Neither editor renders images for this measurement.
        let graphStart = DispatchTime.now().uptimeNanoseconds
        var planned = [(MaterialID, ShaderNodeGraph)]()
        for id in changed {
            var graph = doc.materials[id]!.shaderGraph!
            recolor(&graph, jade: i % 2 == 0)
            try graph.validateNodes()
            planned.append((id, graph))
            #if LINKED
            planned += try MaterialNodeBaker.linkedColorGraphs(graph, for: id, in: doc)
            #endif
        }
        if i > 0 { graphTimes.append(elapsed(graphStart)) }
        precondition(Set(planned.map { $0.0 }) == Set(ids))
        // Start again from the unchanged document and include baking and applying every update.
        let start = DispatchTime.now().uptimeNanoseconds
        for id in changed {
            var graph = doc.materials[id]!.shaderGraph!
            recolor(&graph, jade: i % 2 == 0)
            try apply(MaterialNodeBaker.bake(graph, for: id, in: doc).command())
        }
        if i > 0 { times.append(elapsed(start)) }
        let digests = Set(ids.map { doc.images[doc.materials[$0]!.baseColorTexture!.imageID]!.sha256 })
        precondition(digests.count == 1)
    }
    precondition(zip(ids,before).allSatisfy { doc.materials[$0]!.baseColorTexture!.imageID != $1 })
    try write("Jade")
    print("SHARED_COLOR graph_ms=\(median(graphTimes)) median_ms=\(median(times)) samples=\(times) changed=3 result=\(doc.images[doc.materials[ids[0]]!.baseColorTexture!.imageID]!.sha256)")
}
try main()
