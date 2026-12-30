import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd

struct CPURayHit: Sendable {
    let distance: Float
    let normal: SIMD3<Float>
    let geometric: SIMD3<Float>
    let uv: SIMD2<Float>
    let materialID: MaterialID?
    let pickID: UInt32
    let tint: SIMD4<Float>
    /// Where the ray met its mesh, to look up another UV map there.
    let mesh: Int
    let corners: SIMD3<UInt32>
    let weights: SIMD3<Float>
    /// The fixed number of the copy, see `CopyLooks.number`.
    let copy: UInt32
}

private typealias Point = SIMD3<Float>

private struct RayBounds: Sendable {
    var lo = Point(repeating: .infinity)
    var hi = Point(repeating: -.infinity)
    var center: Point { lo * 0.5 + hi * 0.5 }

    mutating func include(_ point: Point) {
        lo = simd_min(lo, point)
        hi = simd_max(hi, point)
    }

    func transformed(_ basis: simd_float3x3, _ translation: Point) -> Self {
        let half = (hi - lo) * 0.5
        let center = basis * self.center + translation
        let extent = simd_abs(basis.columns.0) * half.x +
            simd_abs(basis.columns.1) * half.y + simd_abs(basis.columns.2) * half.z
        let margin = (simd_abs(center) + extent + 1) * (Float.ulpOfOne * 4)
        return Self(lo: center - extent - margin, hi: center + extent + margin)
    }
}

private struct QueryRay {
    let origin, direction, reciprocal: Point
    let finiteReciprocal: Bool

    init(_ origin: Point, _ direction: Point) {
        self.origin = origin
        self.direction = direction
        reciprocal = 1 / direction
        finiteReciprocal = finitePoint(reciprocal)
    }

    // A rounded reciprocal can split a shared endpoint by a few ulps.
    // A blanket tolerance admits rays outside the window frame. Recompute
    // ambiguous intervals with direct division in the same Float coordinate
    // system as the triangle test, including after an inverse transform.
    @inline(never) private func dividedEntry(_ box: RayBounds, near: Float, far: Float) -> Float {
        var start = near, stop = far
        for axis in 0..<3 {
            let d = direction[axis], o = origin[axis]
            if d == 0 {
                if o < box.lo[axis] || o > box.hi[axis] { return .infinity }
                continue
            }
            let a = (box.lo[axis] - o) / d
            let b = (box.hi[axis] - o) / d
            start = max(start, min(a, b))
            stop = min(stop, max(a, b))
            if stop < start { return .infinity }
        }
        return start
    }

    @inline(__always) private func missed(_ box: RayBounds, start: Float, stop: Float, near: Float, far: Float) -> Float {
        guard start.isFinite, start - stop <= abs(start) * (8 * Float.ulpOfOne) else { return .infinity }
        return dividedEntry(box, near: near, far: far)
    }

    @inline(__always) func entry(_ box: RayBounds, near: Float, far: Float) -> Float {
        // Test all three slabs together on ordinary oblique rays. Preserve
        // the inclusive parallel case (including origins on the plane)
        // without multiplying a zero separation by an infinite reciprocal.
        if finiteReciprocal {
            let a = (box.lo - origin) * reciprocal
            let b = (box.hi - origin) * reciprocal
            let start = max(near, simd_reduce_max(simd_min(a, b)))
            let stop = min(far, simd_reduce_min(simd_max(a, b)))
            return stop < start ? missed(box, start: start, stop: stop, near: near, far: far) : start
        }
        var start = near, stop = far
        for axis in 0..<3 {
            if direction[axis] == 0 {
                if origin[axis] < box.lo[axis] || origin[axis] > box.hi[axis] { return .infinity }
                continue
            }
            // A tiny nonzero direction may also overflow its reciprocal.
            let inv = reciprocal[axis]
            let lo = box.lo[axis] - origin[axis], hi = box.hi[axis] - origin[axis]
            let a = inv.isFinite ? lo * inv : lo / direction[axis]
            let b = inv.isFinite ? hi * inv : hi / direction[axis]
            start = max(start, min(a, b))
            stop = min(stop, max(a, b))
            if stop < start { return missed(box, start: start, stop: stop, near: near, far: far) }
        }
        return start
    }
}

/// A packed binary tree over either object bounds or local triangles. A spatial
/// midpoint split falls back to an index median on degenerate or skewed input.
private struct RayHierarchy: Sendable {
    private struct Node: Sendable {
        var box: RayBounds
        var first, count: Int
        var right = 0
    }
    private var nodes: [Node] = []
    private var order: [Int]
    var bounds: RayBounds? { nodes.first?.box }

    init(boxes: [RayBounds], isCancelled: @Sendable () -> Bool) throws {
        order = Array(boxes.indices)
        if boxes.isEmpty { return }
        nodes.reserveCapacity(boxes.count / 2)
        try build(boxes, 0, boxes.count, 0, isCancelled)
    }

    private mutating func build(_ boxes: [RayBounds], _ first: Int, _ end: Int, _ depth: Int,
                                _ isCancelled: @Sendable () -> Bool) throws {
        if nodes.count.isMultiple(of: 1024), isCancelled() { throw CancellationError() }
        var bounds = RayBounds(), centers = RayBounds()
        for index in first..<end {
            let box = boxes[order[index]]
            bounds.include(box.lo)
            bounds.include(box.hi)
            centers.include(box.center)
        }
        let index = nodes.count
        let n = end - first
        nodes.append(Node(box: bounds, first: first, count: n))
        guard n > 6, depth < 48 else { return }
        let extent = centers.hi - centers.lo
        let axis = extent.x >= extent.y && extent.x >= extent.z ? 0 : (extent.y >= extent.z ? 1 : 2)
        let pivot = centers.center[axis]
        var middle = first
        for i in first..<end where boxes[order[i]].center[axis] < pivot {
            order.swapAt(middle, i)
            middle += 1
        }
        if min(middle - first, end - middle) <= n / 16 { middle = first + n / 2 }
        try build(boxes, first, middle, depth + 1, isCancelled)
        nodes[index].right = nodes.count
        try build(boxes, middle, end, depth + 1, isCancelled)
    }

    func visit(_ ray: QueryRay, near: Float, far: inout Float,
               _ test: (Int, inout Float) -> Void) {
        guard let root = nodes.first, ray.entry(root.box, near: near, far: far).isFinite else { return }
        // Leaves and inverse transforms are immutable. The bounded traversal
        // stack is private to this ray, including during concurrent rendering.
        withUnsafeTemporaryAllocation(of: Int.self, capacity: 50) { stack in
            var count = 1
            stack[0] = 0
            while count != 0 {
                count -= 1
                let index = stack[count]
                let node = nodes[index]
                if node.right == 0 {
                    for i in node.first..<(node.first + node.count) { test(order[i], &far) }
                    continue
                }
                let left = index + 1
                let a = ray.entry(nodes[left].box, near: near, far: far)
                let b = ray.entry(nodes[node.right].box, near: near, far: far)
                if a.isFinite && b.isFinite {
                    stack[count] = a < b ? node.right : left
                    stack[count + 1] = a < b ? left : node.right
                    count += 2
                } else if a.isFinite || b.isFinite {
                    stack[count] = a.isFinite ? left : node.right
                    count += 1
                }
            }
        }
    }
}

private struct RayPrototype: Sendable {
    let display: DisplayMeshHandle
    let hierarchy: RayHierarchy
    let slots: [UInt32]
    /// Colors on the corners, when the mesh has some.
    let colors: [SIMD4<Float>]?
    /// UV maps that a material asks for by name, besides the ordinary one.
    let layers: [UInt32: [SIMD2<Float>]]
    let ordinaryLayer: UInt32?

    init(_ mesh: EvaluatedRenderMesh, layers wanted: Set<UInt32>, isCancelled: @Sendable () -> Bool) throws {
        let display = mesh.displayMesh
        let ordinary = mesh.meshHandle.renderUVLayerID
        var layers = [UInt32: [SIMD2<Float>]]()
        for layer in wanted where layer != ordinary {
            if let values = mesh.meshHandle.uvCoordinates(layerID: layer), values.count == display.vertexCount { layers[layer] = values }
        }
        self.layers = layers
        ordinaryLayer = ordinary
        self.display = display
        colors = PointColors.values(mesh)
        let vertices = display.vertices, indices = display.indices
        var boxes = [RayBounds]()
        boxes.reserveCapacity(indices.count / 3)
        guard indices.count.isMultiple(of: 3) else {
            throw PolyCoreError.invalidOperation("Invalid display triangle count.")
        }
        var slots = [UInt32](repeating: 0, count: indices.count / 3)
        for submesh in display.submeshes {
            let start = Int(submesh.indexOffset), end = start + Int(submesh.indexCount)
            guard start.isMultiple(of: 3), end.isMultiple(of: 3), end <= indices.count else {
                throw PolyCoreError.invalidOperation("Invalid display submesh range.")
            }
            for i in (start / 3)..<(end / 3) { slots[i] = submesh.materialSlot }
        }
        self.slots = slots
        for i in stride(from: 0, to: indices.count, by: 3) {
            if i.isMultiple(of: 4096), isCancelled() { throw CancellationError() }
            var box = RayBounds()
            for j in i..<(i + 3) {
                let id = Int(indices[j])
                guard id < vertices.count else { throw PolyCoreError.invalidOperation("Invalid display vertex index.") }
                let p = vertices[id].position
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite else {
                    throw PolyCoreError.invalidOperation("Non-finite display position.")
                }
                box.include(Point(p.x, p.y, p.z))
            }
            boxes.append(box)
        }
        hierarchy = try RayHierarchy(boxes: boxes, isCancelled: isCancelled)
    }
}

private struct RayInstance: Sendable {
    let inverse: simd_float3x3
    let scale: Point
    let translation: Point
    let mesh: Int
    let slots: [MaterialID?]
    let filteredSlots: UInt64
    let pickID: UInt32
    let tint: SIMD4<Float>
    let copy: UInt32
}

/// Two-level acceleration in world space. A nested placement shares the display
/// vertex, index and triangle hierarchy of its prototype with every sibling.
struct CPURayScene: Sendable {
    private let prototypes: [RayPrototype]
    private let instances: [RayInstance]
    private let instanceBounds: [RayBounds]
    private let hierarchy: RayHierarchy
    private let repeating: [MaterialID: RealSize]
    private let lease: ResourceLease
    var prototypeCount: Int { prototypes.count }
    var instanceCount: Int { instances.count }

    /// - Parameters:
    ///   - layers: UV maps to keep for `uv(of:layer:)`.
    ///   - filteredMaterials: If supplied, `accepting` must accept all other materials
    ///     and unbound slots. Traversal can skip those calls.
    ///     Leave nil for an unrestricted predicate, including hits without a material.
    init(packet: RenderPacket, layers: Set<UInt32> = [], filteredMaterials: Set<MaterialID>? = nil,
         isCancelled: @Sendable () -> Bool = { false }) throws {
        guard !isCancelled() else { throw CancellationError() }
        repeating = packet.materials.compactMapValues { material in
            guard let size = material.realSize, size.spread == .repeat, material.alphaMode == .opaque,
                  material.baseColorTexture?.udimTiles == nil, material.metallicRoughnessTexture?.udimTiles == nil,
                  material.normalTexture?.udimTiles == nil else { return nil }
            return size
        }
        let hosts = packet.instances.map { ($0, Optional<[RenderPlacement]>.none) }
            + packet.instanceBatches.map { ($0.prototype, Optional($0.placements)) }
        var hashes = Set<String>()
        var bytes = 0, placementCount = 0
        for (host, placements) in hosts where host.renderVisible && placements?.isEmpty != true {
            guard let mesh = packet.meshes[host.contentKey] else {
                throw PolyCoreError.invalidOperation("Missing display mesh for '\(host.name)'.")
            }
            placementCount += placements?.count ?? 1
            if hashes.insert(mesh.renderCacheKey).inserted { bytes += mesh.displayMesh.indexCount / 3 * 120 }
        }
        bytes += placementCount * 256
        lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: bytes), priority: .background,
                                                  documentID: packet.documentID)
        var meshes = [RayPrototype](), instances = [RayInstance](), boxes = [RayBounds]()
        instances.reserveCapacity(placementCount)
        boxes.reserveCapacity(placementCount)
        var lookup = [String: Int]()
        for (host, placements) in hosts where host.renderVisible && placements?.isEmpty != true {
            guard let mesh = packet.meshes[host.contentKey] else { continue }
            let key = mesh.renderCacheKey
            let meshIndex: Int
            if let index = lookup[key] { meshIndex = index }
            else {
                meshIndex = meshes.count
                meshes.append(try RayPrototype(mesh, layers: layers, isCancelled: isCancelled))
                lookup[key] = meshIndex
            }
            guard let bounds = meshes[meshIndex].hierarchy.bounds else { continue }
            // Hosts of the same mesh can bind different materials. All placements
            // of this host share the bindings, but still have their own tint.
            var filteredSlots: UInt64 = filteredMaterials == nil ? .max : 0
            if let filteredMaterials, !filteredMaterials.isEmpty {
                for (slot, id) in host.materialSlots.prefix(UInt64.bitWidth).enumerated() {
                    if let id, filteredMaterials.contains(id) { filteredSlots |= 1 << slot }
                }
            }
            let transform = simd_float4x4(SIMD4<Float>(host.worldMatrix.columns.0), SIMD4<Float>(host.worldMatrix.columns.1),
                                         SIMD4<Float>(host.worldMatrix.columns.2), SIMD4<Float>(host.worldMatrix.columns.3))
            func append(_ placement: RenderPlacement?) throws {
                if instances.count.isMultiple(of: 1024), isCancelled() { throw CancellationError() }
                let m = placement.map { transform * $0.localMatrix } ?? transform
                let basis = simd_float3x3(xyz(m.columns.0), xyz(m.columns.1), xyz(m.columns.2))
                let translation = xyz(m.columns.3)
                guard basis.determinant.isFinite, basis.determinant != 0, finitePoint(translation) else {
                    throw PolyCoreError.invalidOperation("Singular CPU render placement for '\(host.name)'.")
                }
                let scale = Point(simd_length(basis.columns.0), simd_length(basis.columns.1), simd_length(basis.columns.2))
                instances.append(RayInstance(inverse: basis.inverse, scale: scale, translation: translation, mesh: meshIndex,
                    slots: host.materialSlots, filteredSlots: filteredSlots,
                    pickID: placement?.pickID ?? host.pickID, tint: placement?.color ?? .one,
                    copy: CopyLooks.number(host.objectID, piece: placement?.stableID)))
                boxes.append(bounds.transformed(basis, translation))
            }
            if let placements {
                for placement in placements { try append(placement) }
            } else { try append(nil) }
        }
        self.instances = instances
        instanceBounds = boxes
        prototypes = meshes
        hierarchy = try RayHierarchy(boxes: boxes, isCancelled: isCancelled)
    }

    /// The place of a hit on the UV map a material asks for. Nil when the mesh does not have that map.
    func uv(of hit: CPURayHit, layer: UInt32?) -> SIMD2<Float>? {
        let mesh = prototypes[hit.mesh]
        guard let layer, layer != mesh.ordinaryLayer else { return hit.uv }
        guard let values = mesh.layers[layer] else { return nil }
        return values[Int(hit.corners.x)] * hit.weights.x + values[Int(hit.corners.y)] * hit.weights.y + values[Int(hit.corners.z)] * hit.weights.z
    }

    /// The processor uses the dominant side of the same projection used by
    /// realSurface in Metal. Distances here include the instance's scale.
    private func repeatUV(_ size: RealSize, uv: SIMD2<Float>, position: Point, normal: Point,
                          instance: RayInstance) -> SIMD2<Float> {
        var q: SIMD2<Float>
        if let width = size.unwrapped {
            q = uv * Float(width)
        } else {
            let n = simd_abs(normal / instance.scale)
            let side = n.x > max(n.y, n.z) ? 0 : n.y > n.z ? 1 : 2
            let a = side == 0 ? 2 : 0, b = side == 1 ? 2 : 1
            let p = position * instance.scale
            q = SIMD2(p[a], side == 1 ? p[b] : -p[b])
            if size.followsLength, let bounds = prototypes[instance.mesh].hierarchy.bounds {
                let extent = (bounds.hi - bounds.lo) * instance.scale
                if extent[a] > extent[b] * 1.05 { q = SIMD2(q.y, -q.x) }
            }
            q += Float(side) * SIMD2<Float>(3.17, 7.31)
        }
        let turn = Float(size.turn * .pi / 180)
        let rotated = SIMD2(q.x * cos(turn) + q.y * sin(turn), q.y * cos(turn) - q.x * sin(turn))
        return rotated / SIMD2(Float(size.meters), Float(size.meters * (size.heightToWidth ?? 1)))
    }

    func intersect(origin: SIMD3<Float>, direction: SIMD3<Float>, near: Float, far: Float,
                   accepting: (CPURayHit) -> Bool = { _ in true }) -> CPURayHit? {
        guard near.isFinite, near <= far, finitePoint(origin), finitePoint(direction),
              simd_length_squared(direction) > 0 else { return nil }
        var distance = far
        var result: CPURayHit?
        let world = QueryRay(origin, direction)
        hierarchy.visit(world, near: near, far: &distance) { index, nearest in
            // A leaf can contain six unrelated placements. Reject misses
            // before transforming the ray or opening the shared mesh.
            guard world.entry(instanceBounds[index], near: near, far: nearest).isFinite else { return }
            let instance = instances[index]
            let mesh = prototypes[instance.mesh]
            // Do not normalize after applying the inverse. This preserves the
            // caller's ray parameter even for nonuniform and reflected scales.
            let ray = QueryRay(instance.inverse * (origin - instance.translation), instance.inverse * direction)
            let vertices = mesh.display.vertices, indices = mesh.display.indices
            mesh.hierarchy.visit(ray, near: near, far: &nearest) { triangle, best in
                let offset = triangle * 3
                let a = vertices[Int(indices[offset])]
                let b = vertices[Int(indices[offset + 1])]
                let c = vertices[Int(indices[offset + 2])]
                let p = point(a.position)
                let ab = point(b.position) - p, ac = point(c.position) - p
                let cross = simd_cross(ray.direction, ac)
                let det = simd_dot(ab, cross)
                guard det.isNormal else { return }
                let t = ray.origin - p
                let u = simd_dot(t, cross) / det
                guard u >= 0 && u <= 1 else { return }
                let q = simd_cross(t, ab)
                let v = simd_dot(ray.direction, q) / det
                guard v >= 0 && u + v <= 1 else { return }
                let d = simd_dot(ac, q) / det
                guard d.isFinite, d >= near, d <= best else { return }
                let w = 1 - u - v
                let n = w * point(a.normal) + u * point(b.normal) + v * point(c.normal)
                let face = simd_length_squared(n) > 1e-14 ? n : simd_cross(ab, ac)
                let normal = simd_normalize(instance.inverse.transpose * face)
                var uv = w * SIMD2(a.uv.x, a.uv.y) + u * SIMD2(b.uv.x, b.uv.y) + v * SIMD2(c.uv.x, c.uv.y)
                let slot = Int(mesh.slots[triangle])
                let material = slot < instance.slots.count ? instance.slots[slot] : nil
                if !repeating.isEmpty, let material, let size = repeating[material] {
                    uv = repeatUV(size, uv: uv, position: p + ab * u + ac * v, normal: face, instance: instance)
                }
                var tint = instance.tint
                if let colors = mesh.colors {
                    tint *= w * colors[Int(indices[offset])] + u * colors[Int(indices[offset + 1])] + v * colors[Int(indices[offset + 2])]
                }
                let geometric = simd_normalize(instance.inverse.transpose * simd_cross(ab, ac))
                let candidate = CPURayHit(distance: d, normal: normal, geometric: geometric, uv: uv,
                    materialID: material,
                    pickID: instance.pickID, tint: tint, mesh: instance.mesh,
                    corners: SIMD3(indices[offset], indices[offset + 1], indices[offset + 2]), weights: Point(w, u, v), copy: instance.copy)
                // Fall back to the predicate for slots beyond the bit set. A rejection
                // must leave both the previous hit and the search interval intact.
                if slot >= UInt64.bitWidth || instance.filteredSlots & (1 << slot) != 0 {
                    guard accepting(candidate) else { return }
                }
                best = d
                result = candidate
            }
        }
        return result
    }
}

private func xyz(_ p: SIMD4<Float>) -> Point { Point(p.x, p.y, p.z) }
private func point(_ p: PGVec3f) -> Point { Point(p.x, p.y, p.z) }
private func finitePoint(_ p: Point) -> Bool { p.x.isFinite && p.y.isFinite && p.z.isFinite }
