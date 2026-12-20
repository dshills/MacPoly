// W01 supplemental experiment. Author through commands, publish through SceneEvaluator,
// materialize through the same validated command as the modifier stack's Apply action.
import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry

private struct Recipe: Decodable {
    let seed: Int
    let cases: [String: Grid]
    struct Grid: Decodable {
        let quads: [Int]
        let size: [Double]
        let translateX, height, seamU: Double
    }
}

private func cage(_ recipe: Recipe, crease: Bool) throws -> MeshHandle {
    let spec = recipe.cases["curved"]!
    let n = spec.quads[0], sx = spec.size[0], sz = spec.size[1]
    precondition(n == spec.quads[1] && n >= 4 && n.isMultiple(of: 4) && n <= 128)
    let px = Double(recipe.seed % 360) * .pi / 180
    let pz = Double((recipe.seed * 2654435761 % (1 << 32)) % 360) * .pi / 180
    let fx = 6 * Double.pi / sx, fz = 4 * Double.pi / sz
    var vertices: [SIMD3<Double>] = []
    var corners: [UInt32] = []
    var uvs: [SIMD2<Float>] = []
    for j in 0...n {
        for i in 0...n {
            let u = Double(i)/Double(n), v = Double(j)/Double(n)
            let x = (u-0.5)*sx, z = (v-0.5)*sz
            let y = spec.height * (0.6*sin(x*fx+px)*cos(z*fz+pz) + 0.4*sin((x+z)*fx*0.5+pz))
            vertices.append(SIMD3(x+spec.translateX,y,z))
            if i == n || j == n { continue }
            let a = j*(n+1)+i
            for index in [a,a+n+1,a+n+2,a+1] {
                corners.append(UInt32(index))
                let shift: Float = u >= spec.seamU ? 0.25 : 0
                uvs.append(SIMD2(Float(index%(n+1))/Float(n)+shift, Float(index/(n+1))/Float(n)))
            }
        }
    }
    let base = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: [UInt32](repeating: 4,count: n*n),
                                           faceVertexIndices: corners, cornerUVs: uvs).get().mesh
    func marked(_ mesh: MeshHandle, at u: Double, flag: UInt32) throws -> MeshHandle {
        let filter = Set(mesh.vertices.filter { $0.position.x == (u-0.5)*sx+spec.translateX }.map(\.id))
        let edges = mesh.edges.filter { filter.contains($0.v0) && filter.contains($0.v1) }.map(\.id)
        precondition(edges.count == n)
        return try mesh.setEdgeFlags(edgeIDs: edges, setFlags: flag).get().mesh
    }
    let seamed = try marked(base,at:spec.seamU,flag:2)
    return crease ? try marked(seamed,at:0.25,flag:4) : seamed
}

private func mirror(_ axis: Axis3D) -> ModifierKind {
    .mirror(axis:axis,weldCenter:false,weldTolerance:0.001,bisect:false)
}

private func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

private struct Measurements: Encodable {
    let name: String
    let publishNS, readNS: UInt64
    let countVEFC: [Int]
    let readSums: [Double]
    let counters: [Int]
}

@inline(never)
private func consume(_ mesh: MeshHandle) -> [Double] {
    var a = SIMD3<Double>.zero
    var b = SIMD2<Double>.zero
    for vertex in mesh.vertices { a += SIMD3(vertex.position.x,vertex.position.y,vertex.position.z) }
    for corner in mesh.corners { b += SIMD2(Double(corner.uv.x),Double(corner.uv.y)) }
    return [a.x,a.y,a.z,b.x,b.y]
}

// Outside timing. Keep dense source indices and float64 positions until the independent comparison.
private func capture(_ mesh: MeshHandle, to dir: URL, name: String) throws {
    let file = dir.appendingPathComponent(name+".mesh")
    precondition(FileManager.default.createFile(atPath:file.path,contents:nil))
    let output = try FileHandle(forWritingTo:file)
    defer { try? output.close() }
    func send<T>(_ values: [T]) throws {
        try values.withUnsafeBytes { try output.write(contentsOf:$0) }
    }
    precondition(mesh.validate().isValid)
    let nv = mesh.vertexCount, ne = mesh.edgeCount, nf = mesh.faceCount
    try send([UInt32(nv),UInt32(ne),UInt32(nf)])
    var xyz = [Double](), edges = [UInt32](), rings = [UInt32](), uv = [Float](), normals = [Double]()
    xyz.reserveCapacity(nv*3)
    edges.reserveCapacity(ne*3)
    rings.reserveCapacity(nf*5)
    uv.reserveCapacity(nf*8)
    normals.reserveCapacity(nf*3)
    for vertex in mesh.vertices {
        let v = vertex.position
        xyz.append(v.x); xyz.append(v.y); xyz.append(v.z)
    }
    for edge in mesh.edges {
        edges.append(pg_mesh_vertex_index(mesh.rawRef,edge.v0))
        edges.append(pg_mesh_vertex_index(mesh.rawRef,edge.v1))
        edges.append(edge.flags)
    }
    let loops = mesh.corners
    for face in mesh.faces {
        precondition(face.cornerCount == 4)
        let n = pg_mesh_face_normal(mesh.rawRef,face.id)
        normals.append(n.x); normals.append(n.y); normals.append(n.z)
        for i in 0..<4 {
            let corner = loops[Int(face.cornerStart)+i]
            let next = loops[Int(face.cornerStart)+(i+1)%4].vertexID
            var edge = PGEdgeRecord()
            precondition(pg_mesh_find_edge(mesh.rawRef,corner.edgeID,&edge))
            precondition((corner.vertexID == edge.v0 && next == edge.v1) ||
                         (corner.vertexID == edge.v1 && next == edge.v0))
            rings.append(pg_mesh_vertex_index(mesh.rawRef,corner.vertexID))
            uv.append(corner.uv.x); uv.append(corner.uv.y)
        }
        rings.append(face.materialSlot)
    }
    try send(xyz); try send(edges); try send(rings); try send(uv); try send(normals)
}

private func execute(_ recipe: Recipe, _ folder: URL, _ crease: Bool) throws -> [Measurements] {
    let source = try cage(recipe, crease:crease)
    let copy = ModifierSpec(kind:.array(count:4, offset:SIMD3(3,0,0),rotationDegrees:.zero,scale:SIMD3(repeating:1)))
    let sub = ModifierSpec(kind:.subdivide(levels:1, viewportLevels:1, preserveBoundaries:true))
    var reflection = ModifierSpec(kind:mirror(.x))
    var observations = [Measurements]()
    func record(_ name:String, _ mesh:MeshHandle, _ start:UInt64, _ counters: [Int] = []) throws {
        let counts = [mesh.vertexCount,mesh.edgeCount,mesh.faceCount,mesh.cornerCount]
        let published = now()
        let sums = consume(mesh)
        let done = now()
        observations.append(.init(name:name,publishNS:published-start,readNS:done-published,
                                  countVEFC:counts,readSums:sums,counters:counters))
        try capture(mesh,to:folder,name:name)
    }
    for (label,mods) in [("mirror",[reflection]),("array",[copy]),("subdivide",[sub]),("stack",[reflection,copy,sub])] {
        let scene = DocumentSnapshot.makeEmpty(name:"Curved")
        let item = SceneObject(name:"Grid",collectionID:scene.rootCollectionID,kind:.mesh(.init(meshID:source.meshID)))
        let history = TransactionHistory(initialSnapshot:scene)
        func commit(_ command:DocumentCommand) {
            let receipt = history.commit(command:command)
            precondition(receipt.isCommitted,"\(receipt)")
        }
        commit(.addObject(object:item,mesh:source,meshName:"Sheet"))
        let evaluator = SceneEvaluator()
        func preview(_ stage:String, _ command:DocumentCommand) throws -> MeshHandle {
            let start = now()
            commit(command)
            let packet = evaluator.evaluate(snapshot:history.committedSnapshot,frame:0,quality:.full)
            precondition(!packet.hasBlockingErrors && packet.meshes.count == 1,"\(packet.diagnostics)")
            let result = packet.meshes.values.first!
            let stats = packet.stats
            try record(stage,result.meshHandle,start,
                       [stats.meshEvaluations,stats.meshCacheHits,stats.displayTriangulations,stats.displayCacheHits])
            precondition(result.displayMesh.indexCount == result.meshHandle.faceCount*6)
            return result.meshHandle
        }
        _ = try preview(label,.batch(commands:mods.map { .addModifier(objectID:item.id,modifier:$0) },label:"Install stack"))
        if label != "stack" { continue }
        reflection.kind = mirror(.z)
        let edited = try preview("edited",.updateModifier(objectID:item.id,modifier:reflection))
        let start = now()
        commit(.applyModifiersThrough(objectID:item.id,modifierID:sub.id,evaluatedMesh:edited))
        let state = history.committedSnapshot
        let data = state.objects[item.id]!.kind.meshData!
        let committed = state.meshes[data.meshID]!
        try record("applied",committed,start)
        precondition(data.modifiers.isEmpty && committed.validate().isValid)
        _ = try history.undo().get()
        let prior = history.committedSnapshot
        precondition(prior.objects[item.id]!.kind.meshData?.modifiers == [reflection,copy,sub])
        precondition(prior.meshes[source.meshID]?.contentHashHex == source.contentHashHex)
    }
    return observations
}

let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
private let recipe = try JSONDecoder().decode(Recipe.self,from:Data(contentsOf:folder.appendingPathComponent("recipe.json")))
private let result = try execute(recipe,folder,CommandLine.arguments.contains("--crease"))
try JSONEncoder().encode(result).write(to:folder.appendingPathComponent("native.json"))
