import simd

public extension MeshHandle {
    /// Rails are numbered by persistent neighbor ID, independent of pick order.
    /// A selected vertex cannot be a stationary target for another selected vertex.
    func slideNeighbors(vertexID: UInt64, excluding selected: Set<UInt64> = []) -> [UInt64] {
        var targets: [UInt64] = []
        visitSlideRails(for: [vertexID], excluding: selected) { _, to in targets.append(to) }
        return targets.sorted()
    }

    /// Number of menu choices valid at every selected vertex.
    func slideNeighborCount(vertexIDs: Set<UInt64>) -> Int {
        var counts: [UInt64: Int] = [:]
        visitSlideRails(for: vertexIDs, excluding: vertexIDs) { from, _ in counts[from, default: 0] += 1 }
        return counts.count == vertexIDs.count ? counts.values.min() ?? 0 : 0
    }

    private func visitSlideRails(for moving: Set<UInt64>, excluding selected: Set<UInt64>,
                                 _ visit: (UInt64, UInt64) -> Void) {
        for edge in edges {
            if moving.contains(edge.v0), !selected.contains(edge.v1) {
                visit(edge.v0, edge.v1)
            }
            if moving.contains(edge.v1), !selected.contains(edge.v0) {
                visit(edge.v1, edge.v0)
            }
        }
    }

    /// Slide each vertex by the same fraction of its chosen incident edge.
    /// Never snap to the endpoint: welding is a separate topology operation.
    func slideVertices(vertexIDs: [UInt64], factor: Double, neighborIndex: Int = 0) throws -> MeshEditResult {
        let moving = Set(vertexIDs)
        guard !moving.isEmpty, moving.count == vertexIDs.count,
              moving.allSatisfy({ findVertex(id: $0) != nil }) else {
            throw PolyCoreError.invalidOperation("Select valid, distinct vertices to slide.")
        }
        guard factor >= 0, factor < 1, neighborIndex >= 0 else {
            throw PolyCoreError.invalidOperation("Choose a neighbor and a slide factor from zero to less than one.")
        }
        var rails: [UInt64: [UInt64]] = [:]
        visitSlideRails(for: moving, excluding: moving) { from, to in rails[from, default: []].append(to) }
        var positions = [SIMD3<Double>]()
        positions.reserveCapacity(vertexCount)
        for vertex in vertices {
            let p = SIMD3<Double>(pgVec3d: vertex.position)
            guard moving.contains(vertex.id) else {
                positions.append(p)
                continue
            }
            guard let targets = rails[vertex.id], targets.indices.contains(neighborIndex),
                  let target = findVertex(id: targets.sorted()[neighborIndex]) else {
                throw PolyCoreError.invalidOperation("Each vertex needs an unselected neighbor at the chosen index.")
            }
            positions.append(p + (SIMD3<Double>(pgVec3d: target.position) - p) * factor)
        }

        // Replace all positions in a single validated clone. Mesh validation
        // detects degeneracy but a reversed face can still be a valid polygon.
        let edited = try rebuildingWithPositions(positions).get()
        let loops = corners
        for face in faces {
            let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
            guard loops[range].contains(where: { moving.contains($0.vertexID) }) else { continue }
            guard simd_dot(faceNormal(faceID: face.id), edited.faceNormal(faceID: face.id)) > 0 else {
                throw PolyCoreError.invalidOperation("Vertex slide would collapse or invert a face.")
            }
        }
        let remap = MeshRemapTable(
            vertexRemaps: [:], edgeRemaps: [:], faceRemaps: [:],
            createdVertices: [], createdEdges: [], createdFaces: [],
            deletedVertices: [], deletedEdges: [], deletedFaces: [],
            selectedResult: vertexIDs.sorted(), discardedSplitNormals: false,
            maxFeasibleWidth: 0, mergedCount: 0)
        return MeshEditResult(mesh: edited, remap: remap, diagnostics: [])
    }

    /// Resolve all disjoint chains and loops against the same unmodified cage.
    func slideEdgeStrips(edgeIDs: [UInt64], factor: Double) throws -> MeshEditResult {
        try slideEdges(edgeIDs: edgeIDs.sorted(), factor: factor).get()
    }
}
