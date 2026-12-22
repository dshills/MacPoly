public enum MeshEdgeRoute: String, CaseIterable, Sendable {
    case rotateClockwise = "model.rotateEdgeClockwise"
    case rotateCounterClockwise = "model.rotateEdgeCounterClockwise"
    case connectPath = "model.connectPath"

    public var domain: ComponentDomain { self == .connectPath ? .vertex : .edge }

    public var title: String {
        switch self {
        case .rotateClockwise: return "Rotate Edge Clockwise"
        case .rotateCounterClockwise: return "Rotate Edge Counterclockwise"
        case .connectPath: return "Connect Vertex Path"
        }
    }

    public var prompt: String {
        self == .connectPath
            ? "Select at least two vertices on each participating edit cage."
            : "Select interior edges that do not share faces."
    }
}

// MARK: - Region and boundary selection

/// A disjoint set of faces. Crossing a selected edge changes side, crossing
/// any other shared edge keeps the same side. This also handles nested rims.
private struct RegionSides {
    private var parent: [Int]
    private var reversed: [Bool]

    init(count: Int) {
        parent = Array(repeating: -1, count: count)
        reversed = Array(repeating: false, count: count)
    }

    mutating func find(_ face: Int) -> (root: Int, side: Bool) {
        guard parent[face] >= 0 else { return (face, false) }
        let ancestor = find(parent[face])
        parent[face] = ancestor.root
        reversed[face] = reversed[face] != ancestor.side
        return (ancestor.root, reversed[face])
    }

    mutating func join(_ a: Int, _ b: Int, acrossLoop: Bool) throws {
        let left = find(a), right = find(b)
        let change = (left.side != right.side) != acrossLoop
        var i = left.root, j = right.root
        if i == j {
            guard !change else {
                throw PolyCoreError.invalidOperation("The selected edges do not separate the surface into two sides.")
            }
            return
        }
        if parent[i] > parent[j] { swap(&i, &j) }
        parent[i] += parent[j]
        parent[j] = i
        reversed[j] = change
    }
}

private struct RegionCounts {
    var same = 0, opposite = 0
    var firstID = UInt64.max
    var firstSide = false

    func chosenSide(larger: Bool) -> Bool {
        if opposite == 0 { return false } // The loop is the outer rim of a sheet.
        let smaller = same == opposite ? firstSide : opposite < same
        return larger ? !smaller : smaller
    }
}

public extension MeshHandle {
    /// An edge belongs to the perimeter when exactly one selected face uses
    /// it. On editable meshes a shared edge occurs at most twice.
    func boundaryLoop(faceIDs: Set<UInt64>, broker: ResourceBroker = .shared,
                      documentID: DocumentID? = nil) throws -> Set<UInt64> {
        guard !isReadOnlyPreview, !faceIDs.isEmpty, faceIDs.count <= faceCount else {
            throw PolyCoreError.invalidOperation("Select a face region on an editable mesh.")
        }
        let lease = try broker.acquire(.init(cpuScratchBytes: edgeCount * 32), documentID: documentID)
        defer { withExtendedLifetime(self) {} }
        defer { lease.release() }
        var boundary = Set<UInt64>()
        let records = corners
        for id in faceIDs {
            guard let face = findFace(id: id) else {
                throw PolyCoreError.invalidOperation("The face selection is out of date.")
            }
            for offset in 0..<Int(face.cornerCount) {
                let edge = records[Int(face.cornerStart) + offset].edgeID
                if !boundary.insert(edge).inserted { boundary.remove(edge) }
            }
        }
        guard !boundary.isEmpty else {
            throw PolyCoreError.invalidOperation("The selected faces have no boundary. Select part of the shell.")
        }
        return boundary
    }

    /// Choose by face count per touched shell. Resolve equal counts by putting
    /// the lowest stable face ID on the smaller side.
    func loopRegion(edgeIDs: Set<UInt64>, larger: Bool = false, broker: ResourceBroker = .shared,
                    documentID: DocumentID? = nil) throws -> Set<UInt64> {
        guard !isReadOnlyPreview, !edgeIDs.isEmpty, edgeIDs.count <= edgeCount else {
            throw PolyCoreError.invalidOperation("Select closed edge loops on an editable mesh.")
        }
        let scratch = edgeCount * 48 + faceCount * 48 + edgeIDs.count * 192
        let lease = try broker.acquire(.init(cpuScratchBytes: scratch), documentID: documentID)
        defer { withExtendedLifetime(self) {} }
        defer { lease.release() }
        var degree = [UInt64: Int]()
        for id in edgeIDs {
            guard let edge = findEdge(id: id) else {
                throw PolyCoreError.invalidOperation("The edge selection is out of date.")
            }
            degree[edge.v0, default: 0] += 1
            degree[edge.v1, default: 0] += 1
        }
        guard degree.values.allSatisfy({ $0 == 2 }) else {
            throw PolyCoreError.invalidOperation("Close each edge loop and remove branches or touching loops.")
        }

        var sides = RegionSides(count: faceCount)
        var first = [UInt64: Int](minimumCapacity: edgeCount)
        let records = corners, polygons = faces
        for (index, face) in polygons.enumerated() {
            for offset in 0..<Int(face.cornerCount) {
                let edge = records[Int(face.cornerStart) + offset].edgeID
                if let adjacent = first.updateValue(index, forKey: edge) {
                    try sides.join(index, adjacent, acrossLoop: edgeIDs.contains(edge))
                }
            }
        }

        // Only include shells incident to the selection. A closed wire alone
        // has no faces and cannot define a region.
        var counts = [Int: RegionCounts]()
        for edge in edgeIDs {
            guard let index = first[edge] else {
                throw PolyCoreError.invalidOperation("Remove loose edges from the selected loops.")
            }
            counts[sides.find(index).root] = RegionCounts()
        }
        for (index, face) in polygons.enumerated() {
            let (root, side) = sides.find(index)
            guard var count = counts[root] else { continue }
            if side { count.opposite += 1 } else { count.same += 1 }
            if face.id < count.firstID { count.firstID = face.id; count.firstSide = side }
            counts[root] = count
        }
        let chosen = counts.mapValues { $0.chosenSide(larger: larger) }
        var result = Set<UInt64>()
        for (index, face) in polygons.enumerated() {
            let (root, side) = sides.find(index)
            if chosen[root] == side { result.insert(face.id) }
        }
        return result
    }
}

public extension SelectionState {
    mutating func selectBoundaryLoop(in snapshot: DocumentSnapshot) throws {
        try convertRegion(in: snapshot, source: .face, target: .edge) { mesh, ids in
            try mesh.boundaryLoop(faceIDs: ids, documentID: snapshot.documentID)
        }
    }

    mutating func selectLoopRegion(in snapshot: DocumentSnapshot, larger: Bool = false) throws {
        try convertRegion(in: snapshot, source: .edge, target: .face) { mesh, ids in
            try mesh.loopRegion(edgeIDs: ids, larger: larger, documentID: snapshot.documentID)
        }
    }

    private mutating func convertRegion(in scene: DocumentSnapshot, source: ComponentDomain, target: ComponentDomain,
                                        query: (MeshHandle, Set<UInt64>) throws -> Set<UInt64>) throws {
        guard mode == .edit, domain == source, totalComponentCount > 0,
              let activeObjectID, selectedObjectIDs.contains(activeObjectID) else {
            throw PolyCoreError.invalidOperation(source == .face ? "Select faces in Edit Mode." : "Select closed edge loops in Edit Mode.")
        }
        var next = self
        next.clearComponentSelection()
        next.domain = target
        for object in selectedObjectIDs {
            let ids = components(for: object)[source]
            guard !ids.isEmpty else { continue }
            guard let meshID = scene.objects[object]?.kind.meshData?.meshID, let mesh = scene.meshes[meshID],
                  scene.effectiveViewportVisible(objectID: object), !scene.effectiveLocked(objectID: object) else {
                throw PolyCoreError.invalidOperation("Select visible, unlocked meshes.")
            }
            var group = MeshComponentSelection()
            group[target] = try query(mesh, ids)
            group.active = group[target].min()
            next.setComponents(group, for: object)
        }
        self = next
    }
}
