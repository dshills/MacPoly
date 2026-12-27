import Foundation
import PolyCore
import PolyGeometry
import simd

extension MeshObjectData {
    /// Both USD and FBX export the full render stack, regardless of viewport levels.
    var hasRenderSubdivision: Bool {
        modifiers.contains { modifier in
            guard modifier.enabled, modifier.hiddenIn?.contains(.finalRender) != true,
                  case .subdivide(let levels, _, _, _) = modifier.kind else { return false }
            return levels > 0
        }
    }
}

/// Subdivision that the program which opens a USD file does itself, after the bones. The file holds the coarse mesh.
///
/// USD and the Subdivide modifier follow the same rules (Catmull-Clark) for faces, edges, points, open borders and full creases.
/// They differ for creases of a part weight: those get softer with each level in USD and stay the same here.
struct USDSmoothing {
    /// Corners of the open border that belong to one face keep their place.
    let pinsCorners: Bool
    let levels: Int

    /// Takes the Subdivide modifiers off the end of a stack. Nil if the last thing that changes the shape is something else.
    static func taken(from data: MeshObjectData) -> (smoothing: USDSmoothing, coarse: MeshObjectData)? {
        guard data.geometryGraph == nil else { return nil }
        var coarse = data, pins: Bool?, total = 0
        coarse.modifiers.removeAll { $0.hiddenIn?.contains(.finalRender) == true }
        while let last = coarse.modifiers.lastIndex(where: \.enabled), case .subdivide(let levels, _, _, let pinned) = coarse.modifiers[last].kind {
            if levels > 0 {
                guard pins == nil || pins == pinned else { return nil }
                pins = pinned
                total = min(MeshBudget.subdivisionLevels, total + levels)
            }
            coarse.modifiers.remove(at: last)
        }
        return pins.map { (USDSmoothing(pinsCorners: $0, levels: total), coarse) }
    }

    /// What the smoothing of USD would do in another way than the modifier.
    static func obstacle(_ mesh: MeshHandle) -> USDCharacters.Obstacle? {
        withExtendedLifetime(mesh) {
            // The saved triangles alone cannot tell a USD reader when to restore the parent quad.
            if mesh.hasQuadSplits {
                return .init(cause: "Subdivide can restore split quads as the mesh moves", remedy: "disable Subdivide")
            }
            var uses = [UInt64: Int](), borders = [UInt64: Int]()
            for corner in mesh.corners { uses[corner.edgeID, default: 0] += 1 }
            for edge in mesh.edges {
                let weight = pg_edge_crease_weight(edge.flags), count = uses[edge.id] ?? 0
                if weight > 0, weight < 1 { return .init(cause: "other programs smooth edges with a part crease in another way", remedy: "set these creases to 0 or 1") }
                if count == 0 || count > 2 { return .init(cause: "other programs smooth loose edges, or edges with more than two faces, in another way", remedy: "remove these edges") }
                if count == 1 { for end in [edge.v0, edge.v1] { borders[end, default: 0] += 1 } }
            }
            if borders.values.contains(where: { $0 > 2 }) { return .init(cause: "other programs smooth points where two borders touch in another way", remedy: "split these points") }
            if mesh.faces.contains(where: { $0.flags & UInt32(PG_FACE_SCULPT_HIDDEN.rawValue) != 0 }) { return .init(cause: "some of its faces are hidden", remedy: "show or delete them") }
            return nil
        }
    }

    /// Edges that stay sharp, as pairs of places in the list of points.
    static func creases(_ mesh: MeshHandle, place: [UInt64: Int]) -> [Int] {
        withExtendedLifetime(mesh) {
            mesh.edges.flatMap { edge -> [Int] in
                guard pg_edge_crease_weight(edge.flags) >= 1, let a = place[edge.v0], let b = place[edge.v1] else { return [] }
                return [a, b]
            }
        }
    }

    func write(creases: [Int], indent: String, into lines: inout [String]) {
        lines.append("\(indent)uniform token subdivisionScheme = \"catmullClark\"")
        lines.append("\(indent)uniform token interpolateBoundary = \"\(pinsCorners ? "edgeAndCorner" : "edgeOnly")\"")
        // USD defines the limit surface. Remember our discrete render level for a round trip.
        lines.append("\(indent)custom int macpoly:subdivisionLevels = \(levels)")
        // Texture places are spread evenly here, without following the curve of the surface.
        lines.append("\(indent)uniform token faceVaryingLinearInterpolation = \"all\"")
        guard !creases.isEmpty else { return }
        lines.append("\(indent)int[] creaseIndices = [\(USDText.list(count: creases.count) { i, text in text.integer(creases[i]) })]")
        lines.append("\(indent)int[] creaseLengths = [\(USDText.list(count: creases.count / 2) { _, text in text.integer(2) })]")
        // From 10 on, USD keeps an edge sharp at every level.
        lines.append("\(indent)float[] creaseSharpnesses = [\(USDText.list(count: creases.count / 2) { _, text in text.integer(10) })]")
    }
}
