import PolyGeometry

/// Selection in mesh-local coordinates. A fill is a topology corridor,
/// independent of metric weights, face stepping and checker intervals.
public struct MeshPathOptions: Sendable, Hashable {
    public enum Route: Int, Sendable, Hashable { case distance, fewestSteps, fill }
    public var route: Route
    public var faceStep: Bool
    public var selected, skipped, offset: Int

    public init(route: Route = .distance, faceStep: Bool = false,
                selected: Int = 1, skipped: Int = 0, offset: Int = 0) {
        self.route = route
        self.faceStep = faceStep
        self.selected = selected
        self.skipped = skipped
        self.offset = offset
    }
}

public extension MeshHandle {
    /// IDs follow the route starting at `from`. Fill produces sorted stable IDs.
    /// Both original endpoints stay selected under every checker pattern.
    func shortestPath(in domain: ComponentDomain, from start: UInt64, to end: UInt64,
                      options: MeshPathOptions = .init(), broker: ResourceBroker = .shared,
                      documentID: DocumentID? = nil) throws -> [UInt64] {
        guard options.route == .fill || ((1...1_000_000).contains(options.selected) &&
              (0...1_000_000).contains(options.skipped)) else {
            throw PolyCoreError.invalidOperation("Select 1–1000000 elements and skip 0–1000000 per repeat.")
        }
        let states: Int
        switch domain {
        case .vertex: states = vertexCount
        case .face: states = faceCount
        case .edge: states = options.route == .fill ? vertexCount : edgeCount * (options.faceStep ? 1 : 2)
        }
        let centers = options.route == .distance && (domain == .face || (domain == .edge && options.faceStep))
        let scratch = states * (options.route == .fill ? 16 : 112) + (centers ? faceCount * 24 : 0)
        let capacity = domain == .vertex ? vertexCount : (domain == .edge ? edgeCount : faceCount)
        let lease = try broker.acquire(.init(cpuScratchBytes: scratch + capacity * 24), documentID: documentID)
        defer { lease.release() }
        var result = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&result) }
        let status = pg_mesh_shortest_path(rawRef, MeshDomain(componentDomain: domain).pgDomain, start, end,
            options.route == .fewestSteps, options.faceStep, options.route == .fill, &result)
        switch status {
        case PG_OK: break
        case PG_ERR_EMPTY_RESULT:
            throw PolyCoreError.invalidOperation("The endpoints are disconnected. Select two elements in one island.")
        case PG_ERR_INVALID_ARGUMENT:
            throw PolyCoreError.invalidOperation("Choose two different endpoints from the current mesh domain.")
        default: throw PolyCoreError.invalidOperation("Shortest path failed (geometry error \(status.rawValue)).")
        }
        let ids = UnsafeBufferPointer(start: result.ids, count: result.count)
        if options.route == .fill || options.skipped == 0 { return Array(ids) }
        let period = options.selected + options.skipped
        let shift = (options.offset % period + period) % period
        return ids.enumerated().compactMap { index, id in
            id == start || id == end || (index + shift) % period < options.selected ? id : nil
        }
    }
}

public extension SelectionState {
    /// Ignore empty cages. Reject ambiguous cages before publishing any change.
    mutating func selectShortestPath(in snapshot: DocumentSnapshot, options: MeshPathOptions = .init()) throws {
        guard mode == .edit, !selectedObjectIDs.isEmpty, totalComponentCount > 0 else {
            throw PolyCoreError.invalidOperation("In Edit Mode, select two vertices, two edges or two faces.")
        }
        var next = self
        for object in selectedObjectIDs {
            let group = components(for: object)
            let pair = group[domain]
            guard !pair.isEmpty else { continue }
            guard pair.count == 2,
                  let first = group.active.flatMap({ pair.contains($0) ? $0 : nil }) ?? pair.min(),
                  let last = pair.first(where: { $0 != first }),
                  let meshID = snapshot.objects[object]?.kind.meshData?.meshID,
                  let mesh = snapshot.meshes[meshID], snapshot.effectiveViewportVisible(objectID: object),
                  !snapshot.effectiveLocked(objectID: object) else {
                throw PolyCoreError.invalidOperation("Select exactly two endpoints per visible, unlocked mesh.")
            }
            let ids = try mesh.shortestPath(in: domain, from: first, to: last, options: options,
                                            documentID: snapshot.documentID)
            var result = MeshComponentSelection()
            result[domain] = Set(ids)
            result.active = first
            next.setComponents(result, for: object)
        }
        self = next
    }
}
