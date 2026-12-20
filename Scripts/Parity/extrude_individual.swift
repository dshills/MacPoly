import Foundation
import PolyCore

// Read back authored mesh data rather than display triangles.
@main enum IndividualExtrudeProbe {
    struct Input: Decodable {
        var vertices: [SIMD3<Double>]
        var faces: [[UInt32]]
        var selection: [Int]
        var distance: Double
        var uv, detail: [SIMD2<Float>]
        var color: [SIMD4<Float>]
    }
    struct Loop: Encodable {
        let v: Int
        let uv, detail: SIMD2<Float>
        let color: SIMD4<Float>
    }
    struct Face: Encodable {
        let selected, smooth: Bool
        let material: UInt32
        let loops: [Loop]
    }
    struct Result: Encodable {
        let vertices: [SIMD3<Double>]
        let edges: [[Int]]
        let faces: [Face]
    }

    static func sample(_ input:Input) throws -> Result {
        var source = try MeshHandle.buildFromRaw(positions:input.vertices,
            faceCornerCounts:input.faces.map { UInt32($0.count) },faceVertexIndices:input.faces.flatMap { $0 },
            cornerUVs:input.uv,faceMaterialSlots:input.faces.indices.map { UInt32($0) }).get().mesh
        for (i,face) in Array(source.faces).enumerated() {
            source = try source.setFaceAttributes(faceIDs:[face.id],smooth:i % 2 == 1).get().mesh
        }
        source = try source.setEdgeFlags(edgeIDs:source.edges.map(\.id),setFlags:3).get().mesh
        source = try source.addingUVLayer(name:"Detail",coordinates:input.detail)
        source = try source.addingColorLayer(name:"Paint",colors:input.color)
        let selected = input.selection.map { source.faces[$0].id }
        let edit = try source.extrudeIndividualFaces(faceIDs:selected,distance:input.distance).get()
        let mesh = edit.mesh
        guard mesh.validate().isValid, Set(edit.remap.selectedResult) == Set(selected),
              let uvs = mesh.uvCoordinates(layerID:0), let detail = mesh.uvCoordinates(layerID:1),
              let colors = mesh.cornerColors() else { throw CocoaError(.fileReadCorruptFile) }
        let byID = Dictionary(uniqueKeysWithValues:mesh.vertices.enumerated().map { ($1.id,$0) })
        let vertices = mesh.vertices.map { SIMD3($0.position.x,$0.position.y,$0.position.z) }
        let edges = mesh.edges.map { [byID[$0.v0]!,byID[$0.v1]!,Int($0.flags)] }
        let faces = mesh.faces.map { face in
            let loops = (Int(face.cornerStart)..<Int(face.cornerStart+face.cornerCount)).map {
                Loop(v:byID[mesh.corners[$0].vertexID]!,uv:uvs[$0],detail:detail[$0],color:colors[$0])
            }
            return Face(selected:edit.remap.selectedResult.contains(face.id),smooth:face.flags & 1 != 0,
                        material:face.materialSlot,loops:loops)
        }
        return Result(vertices:vertices,edges:edges,faces:faces)
    }
    static func main() throws {
        let inputs = try JSONDecoder().decode([Input].self,from:FileHandle.standardInput.readDataToEndOfFile())
        FileHandle.standardOutput.write(try JSONEncoder().encode(inputs.map(sample)))
    }
}
