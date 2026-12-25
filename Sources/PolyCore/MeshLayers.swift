import CoreGraphics
import Foundation
import PolyGeometry
import simd

public struct MeshLayerInfo: Identifiable, Sendable, Hashable {
    public let id: UInt32
    public let name: String
    public let active: Bool
    public let render: Bool
}

public extension DisplayMeshHandle {
    /// Triangulation emits exactly one vertex per authored corner, in order.
    var cornerIndices: Range<UInt32> { 0..<UInt32(vertexCount) }
}

public extension MeshHandle {
    var hasCustomLayers: Bool { pg_mesh_has_custom_layers(rawRef) }
    var uvLayers: [MeshLayerInfo] { layerList(color: false) }
    /// The layers that people see. The color under the paint, baked light and the ties to a palette have layers of their own that go along with them.
    var colorLayers: [MeshLayerInfo] { paintLayers.filter { !PaintGround.isHidden($0.name) } }
    /// Every layer that holds colors, with the color under the paint.
    internal var paintLayers: [MeshLayerInfo] { allColorLayers.filter { !$0.name.hasPrefix(PaletteKeys.prefix) && !$0.name.hasPrefix(PointLightMark.prefix) } }
    internal var allColorLayers: [MeshLayerInfo] { layerList(color: true) }
    /// Room for one more color layer.
    var canAddColorLayer: Bool { allColorLayers.count < 8 }
    var activeUVLayerID: UInt32 { uvLayers.first(where: \.active)?.id ?? 0 }
    var renderUVLayerID: UInt32 { uvLayers.first(where: \.render)?.id ?? 0 }
    var activeColorLayerID: UInt32? { colorLayers.first(where: \.active)?.id }
    var renderColorLayerID: UInt32? { colorLayers.first(where: \.render)?.id }

    private func layerList(color: Bool) -> [MeshLayerInfo] {
        (0..<pg_mesh_layer_count(rawRef, color)).compactMap { index in
            var info = PGLayerInfo()
            guard pg_mesh_layer_info(rawRef, color, index, &info), let name = info.name else { return nil }
            return MeshLayerInfo(id: info.id, name: String(cString: name), active: info.active, render: info.render)
        }
    }

    /// Corner-domain UVs in display vertex order. Nil selects the render layer.
    func uvCoordinates(layerID: UInt32? = nil) -> [SIMD2<Float>]? {
        let id = layerID ?? renderUVLayerID
        if id == activeUVLayerID { return corners.map { SIMD2($0.uv.x, $0.uv.y) } }
        guard uvLayers.contains(where: { $0.id == id }) else { return nil }
        if cornerCount == 0 { return [] }
        guard let uv = pg_mesh_inactive_uv_layer(rawRef, id) else { return nil }
        return withExtendedLifetime(self) {
            UnsafeBufferPointer(start: uv, count: cornerCount).map { SIMD2($0.x, $0.y) }
        }
    }

    /// Linear RGBA per corner. No color layer means no vertex tint.
    func cornerColors(layerID: UInt32? = nil) -> [SIMD4<Float>]? {
        guard let id = layerID ?? renderColorLayerID, allColorLayers.contains(where: { $0.id == id }) else { return nil }
        if cornerCount == 0 { return [] }
        guard let colors = pg_mesh_color_layer(rawRef, id) else { return nil }
        return withExtendedLifetime(self) {
            UnsafeBufferPointer(start: colors, count: cornerCount).map { SIMD4($0.x, $0.y, $0.z, $0.w) }
        }
    }

    /// Omit coordinates to duplicate the current edit map and its pins.
    func addingUVLayer(name: String, coordinates: [SIMD2<Float>]? = nil) throws -> MeshHandle {
        try editLayer(PG_LAYER_ADD, name: name, uv: coordinates)
    }

    func replacingUVLayer(_ id: UInt32, coordinates: [SIMD2<Float>]) throws -> MeshHandle {
        try editLayer(PG_LAYER_REPLACE, id: id, uv: coordinates)
    }

    func activatingUVLayer(_ id: UInt32) throws -> MeshHandle {
        if id == activeUVLayerID { return self }
        return try editLayer(PG_LAYER_EDIT, id: id)
    }

    func settingRenderUVLayer(_ id: UInt32) throws -> MeshHandle {
        if id == renderUVLayerID { return self }
        return try editLayer(PG_LAYER_RENDER, id: id)
    }

    func addingColorLayer(name: String, colors: [SIMD4<Float>]? = nil) throws -> MeshHandle {
        try editLayer(PG_LAYER_ADD, color: true, name: name, colors: colors ?? groundColors).choosingShownLayer()
    }

    /// Corners that get another color no longer follow a palette.
    func replacingColorLayer(_ id: UInt32, colors: [SIMD4<Float>]) throws -> MeshHandle {
        guard var keys = paletteKeys(layerID: id), let old = cornerColors(layerID: id), old.count == colors.count else { return try replacingLayerColors(id, colors: colors) }
        for i in colors.indices where colors[i] != old[i] { keys[i] = PaletteKeys.outside }
        return try settingColors(colors, keys: keys, layerID: id)
    }

    internal func replacingLayerColors(_ id: UInt32, colors: [SIMD4<Float>]) throws -> MeshHandle {
        try editLayer(PG_LAYER_REPLACE, id: id, color: true, colors: colors)
    }
    internal func addingRawColorLayer(name: String, colors: [SIMD4<Float>]) throws -> MeshHandle {
        try editLayer(PG_LAYER_ADD, color: true, name: name, colors: colors).choosingShownLayer()
    }

    /// A layer that people do not see never stands in for one that they do.
    private func choosingShownLayer() throws -> MeshHandle {
        guard let first = colorLayers.first else { return self }
        let edited = activeColorLayerID == nil ? try activatingColorLayer(first.id) : self
        return edited.renderColorLayerID == nil ? try edited.settingRenderColorLayer(first.id) : edited
    }

    internal func removingRawColorLayer(_ id: UInt32) throws -> MeshHandle { try editLayer(PG_LAYER_DELETE, id: id, color: true) }

    func activatingColorLayer(_ id: UInt32) throws -> MeshHandle {
        try editLayer(PG_LAYER_EDIT, id: id, color: true)
    }

    func settingRenderColorLayer(_ id: UInt32) throws -> MeshHandle {
        try editLayer(PG_LAYER_RENDER, id: id, color: true)
    }

    func renamingLayer(_ id: UInt32, color: Bool = false, name: String) throws -> MeshHandle {
        let renamed = try editLayer(PG_LAYER_RENAME, id: id, color: color, name: name)
        guard color, let keys = keyLayer(of: id) else { return renamed }
        return try renamed.editLayer(PG_LAYER_RENAME, id: keys, color: true, name: PaletteKeys.layerName(for: name))
    }

    func movingLayer(_ id: UInt32, color: Bool = false, to index: Int) throws -> MeshHandle {
        let shown = color ? colorLayers : [], all = color ? allColorLayers : []
        let place = shown.indices.contains(index) ? all.firstIndex { $0.id == shown[index].id } ?? index : index
        return try editLayer(PG_LAYER_MOVE, id: id, color: color, destination: place)
    }

    func removingLayer(_ id: UInt32, color: Bool = false) throws -> MeshHandle {
        let bare = color ? try keyLayer(of: id).map { try removingRawColorLayer($0) } ?? self : self
        let next = try bare.editLayer(PG_LAYER_DELETE, id: id, color: color)
        guard color else { return next }
        // With the last layer that people see, the color under the paint goes as well.
        guard next.colorLayers.isEmpty, let ground = next.groundLayerID else { return try next.choosingShownLayer() }
        let rest = try next.keyLayer(of: ground).map { try next.removingRawColorLayer($0) } ?? next
        return try rest.removingRawColorLayer(ground)
    }

    private func editLayer(_ action: PGLayerAction, id: UInt32 = 0, color: Bool = false,
                           destination: Int = 0, name: String = "", uv: [SIMD2<Float>]? = nil,
                           colors: [SIMD4<Float>]? = nil) throws -> MeshHandle {
        if action == PG_LAYER_ADD || action == PG_LAYER_RENAME {
            let layers = color ? allColorLayers : uvLayers
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name.utf8.count <= 127, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  !layers.contains(where: { $0.name == name && ($0.id != id || action == PG_LAYER_ADD) }) else {
                throw PolyCoreError.invalidOperation("Give each layer a unique name up to 127 UTF-8 bytes.")
            }
        }
        let count = uv?.count ?? colors?.count
        guard destination >= 0, count == nil || count == cornerCount else {
            throw PolyCoreError.invalidOperation("Supply exactly one value per mesh corner and a nonnegative index.")
        }
        let pairs = uv?.map { PGVec2f(x: $0.x, y: $0.y) } ?? []
        let rgba = colors?.map { PGVec4f(x: $0.x, y: $0.y, z: $0.z, w: $0.w) } ?? []
        var result: PGMeshRef?
        let status = pairs.withUnsafeBufferPointer { uvBuffer in
            rgba.withUnsafeBufferPointer { colorBuffer in
                pg_mesh_edit_layer(rawRef, color, action, id, destination, name,
                    uv == nil ? nil : uvBuffer.baseAddress, colors == nil ? nil : colorBuffer.baseAddress,
                    count ?? 0, &result)
            }
        }
        guard status == PG_OK, let result else {
            throw makeGeometryError(status, diagnostics: [], fallback:
                "Layer edit failed. Check map ID, finite data, layer count (8 per kind), memory limit and destination.")
        }
        return MeshHandle(takingOwnership: result)
    }
}

extension MeshHandle {
    func requireLayerReferences(_ material: MaterialResource) throws {
        for binding in material.allTextureBindings {
            if let id = binding.uvLayerID, !uvLayers.contains(where: { $0.id == id }) {
                throw PolyCoreError.invalidOperation("Material '\(material.name)' needs UV layer \(id). Reassign its texture coordinates before removing or switching maps.")
            }
        }
    }

    func requireLayerTransfer(from source: MeshHandle) throws {
        if source.hasCustomLayers && !hasCustomLayers {
            throw PolyCoreError.invalidOperation("This operation cannot transfer the mesh's custom UV and color layers. No changes were applied.")
        }
    }
}

// MARK: - Interactive UV selection

public enum UVPickMode: String, CaseIterable, Sendable {
    case point = "Point"
    case edge = "Edge"
    case face = "Face"
    case island = "Island"
}

public enum UVSelectionTransform: String, CaseIterable, Sendable {
    case flipU = "Flip U"
    case flipV = "Flip V"
    case alignU = "Align U (Vertical)"
    case alignV = "Align V (Horizontal)"

    public var isAlignment: Bool { self == .alignU || self == .alignV }
}

public extension MeshHandle {
    /// Use the same active map, seams and endpoint tolerance as Pack UV Islands.
    func linkedUVSelection(faceIDs: Set<UInt64> = [], cornerIDs: Set<UInt64> = []) throws -> MeshComponentSelection {
        guard !faceIDs.isEmpty || !cornerIDs.isEmpty else {
            throw PolyCoreError.invalidOperation("Select a UV point or face first.")
        }
        var result = MeshComponentSelection()
        for island in try uvGetIslands().get()
            where !faceIDs.isDisjoint(with: island.faceIDs) || !cornerIDs.isDisjoint(with: island.cornerIDs) {
            result.faces.formUnion(island.faceIDs)
            result.corners.formUnion(island.cornerIDs)
        }
        guard faceIDs.isSubset(of: result.faces), cornerIDs.isSubset(of: result.corners) else {
            throw PolyCoreError.invalidOperation("The UV selection changed. Select the points or faces again.")
        }
        result.active = faceIDs.min() ?? result.faces.min()
        return result
    }

    /// Return the first polygon under the UV cursor in mesh order. Test
    /// bounds before constructing a path, including on concave n-gons.
    func uvPick(at point: SIMD2<Float>, mode: UVPickMode, radius: Float) throws -> MeshComponentSelection? {
        var result = MeshComponentSelection()
        if mode == .point {
            result.corners = try uvPointIDs(near: point, radius: radius)
            return result.corners.isEmpty ? nil : result
        }
        if mode == .edge {
            let layout = try UVLayout(self)
            guard let index = layout.line(near: point, radius: radius) else { return nil }
            var marks = [Bool](repeating: false, count: layout.points.count)
            marks[Int(layout.lines[index].a)] = true
            marks[Int(layout.lines[index].b)] = true
            result.corners = layout.cornerIDs(marks)
            result.edges = [corners[Int(layout.lineCorners[index])].edgeID]
            return result
        }
        let records = corners
        for face in faces {
            let start = Int(face.cornerStart), end = start + Int(face.cornerCount)
            guard face.cornerCount >= 3, end <= records.count else { continue }
            var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
            for i in start..<end {
                let p = SIMD2(records[i].uv.x, records[i].uv.y)
                lo = simd_min(lo, p)
                hi = simd_max(hi, p)
            }
            guard lo.x <= point.x, lo.y <= point.y, hi.x >= point.x, hi.y >= point.y else { continue }
            let path = CGMutablePath()
            for i in start..<end {
                let p = CGPoint(x: CGFloat(records[i].uv.x), y: CGFloat(records[i].uv.y))
                if i == start { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            guard path.contains(CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))) else { continue }
            if mode == .island { return try linkedUVSelection(faceIDs: [face.id]) }
            result.faces = [face.id]
            result.corners = Set(records[start..<end].map(\.id))
            result.active = face.id
            return result
        }
        return nil
    }

    /// Pick coincident loops at one mesh vertex on one island. Stacked geometry
    /// and the other side of a split stay independent.
    private func uvPointIDs(near uv: SIMD2<Float>, radius: Float) throws -> Set<UInt64> {
        guard radius.isFinite, radius > 0 else { return [] }
        let records = corners
        var best = radius * radius
        var picked: PGCornerRecord?
        for c in records {
            let d = simd_distance_squared(SIMD2(c.uv.x, c.uv.y), uv)
            if d < best {
                picked = c
                best = d
            }
        }
        guard let hit = picked else { return [] }
        var ids = Set<UInt64>()
        for c in records where c.vertexID == hit.vertexID &&
            abs(c.uv.x - hit.uv.x) <= 1e-4 && abs(c.uv.y - hit.uv.y) <= 1e-4 {
            ids.insert(c.id)
        }
        if ids.count > 1 {
            let island = try linkedUVSelection(cornerIDs: [hit.id])
            ids.formIntersection(island.corners)
        }
        return ids
    }

    /// Reflect across, or line up with, the center of the selected UV bounds.
    func transformingUVSelection(_ action: UVSelectionTransform, cornerIDs: Set<UInt64>) throws -> MeshHandle {
        let records = corners
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        var found = 0
        for c in records where cornerIDs.contains(c.id) {
            let uv = SIMD2(c.uv.x, c.uv.y)
            lo = simd_min(lo, uv)
            hi = simd_max(hi, uv)
            found += 1
        }
        guard found >= 2, found == cornerIDs.count else {
            throw PolyCoreError.invalidOperation("Select at least two UV points on the active mesh.")
        }
        let axis = (action == .alignU || action == .flipU) ? 0 : 1
        guard lo[axis] != hi[axis] else { return self }
        let pivot = lo * 0.5 + hi * 0.5
        var scale = SIMD2<Float>.one
        scale[axis] = action.isAlignment ? 0 : -1
        if action.isAlignment {
            for face in faces {
                let start = Int(face.cornerStart)
                if records[start..<(start + Int(face.cornerCount))].allSatisfy({ cornerIDs.contains($0.id) }) {
                    throw PolyCoreError.invalidOperation("Align would flatten a whole face. Select individual UV points.")
                }
            }
        }
        return try uvTransformCorners(cornerIDs: Array(cornerIDs), translate: .zero, rotationRadians: 0,
                                      scale: scale, pivot: pivot).get().mesh
    }
}

public extension SelectionState {
    /// Box and lasso picks. They replace, add to or take away from the selection.
    mutating func selectUVRegion(_ picked: MeshComponentSelection, on mesh: MeshHandle, adding: Bool, removing: Bool) {
        if !picked.edges.isEmpty { selectUVEdges(picked, on: mesh, adding ? .add : removing ? .remove : .replace); return }
        if !picked.faces.isEmpty || !picked.corners.isEmpty {
            if removing {
                // Remove what is selected, never add the rest.
                var part = picked
                part.faces.formIntersection(selectedFaceIDs)
                part.corners.formIntersection(selectedCornerIDs.isEmpty ? UVSelection.corners(of: selectedFaceIDs, on: mesh) : selectedCornerIDs)
                if !part.corners.isEmpty, part.faces.isEmpty == selectedFaceIDs.isEmpty { selectUV(part, on: mesh, additive: true) }
                return
            }
            var whole = picked
            if adding, picked.faces.isEmpty == selectedFaceIDs.isEmpty {
                whole.faces.formUnion(selectedFaceIDs)
                whole.corners.formUnion(selectedCornerIDs.isEmpty ? UVSelection.corners(of: selectedFaceIDs, on: mesh) : selectedCornerIDs)
            }
            selectUV(whole, on: mesh, additive: false)
        } else if !adding && !removing {
            selectUV(MeshComponentSelection(), on: mesh, additive: false)
        }
    }

    private enum EdgeChange { case replace, toggle, add, remove }

    /// Edges are kept as edges, because two selected points do not always mean the edge between them. The corners say
    /// which side of an open edge is meant.
    private mutating func selectUVEdges(_ picked: MeshComponentSelection, on mesh: MeshHandle, _ change: EdgeChange) {
        let old = selectedFaceIDs.isEmpty && !selectedCornerIDs.isEmpty ? selectedEdgeIDs : []
        var edges = picked.edges, corners = picked.corners
        if change != .replace, !old.isEmpty {
            // Picking the other side of a selected edge adds that side.
            let removes = change == .remove || (change == .toggle && edges.isSubset(of: old) && corners.isSubset(of: selectedCornerIDs))
            guard let layout = try? UVLayout(mesh) else { return }
            (edges, corners) = removes
                ? layout.sides(ofEdges: old, within: layout.marks(selectedCornerIDs), without: edges, droppedMarks: layout.marks(corners))
                : layout.sides(ofEdges: old.union(edges), within: layout.marks(corners.union(selectedCornerIDs)))
        } else if change == .remove { return }
        domain = .face
        selectedVertexIDs.removeAll()
        selectedFaceIDs.removeAll()
        selectedEdgeIDs = edges
        selectedCornerIDs = corners
        activeElementID = nil
    }

    /// Point, edge and polygon picks are exclusive. Shift toggles within either
    /// group, with a partially selected island expanded on the first click.
    mutating func selectUV(_ picked: MeshComponentSelection, on mesh: MeshHandle, additive: Bool) {
        if !picked.edges.isEmpty { selectUVEdges(picked, on: mesh, additive ? .toggle : .replace); return }
        domain = .face
        if !additive || !selectedEdgeIDs.isEmpty || picked.faces.isEmpty != selectedFaceIDs.isEmpty {
            selectedFaceIDs.removeAll()
            selectedCornerIDs.removeAll()
        } else if !picked.faces.isEmpty && !selectedFaceIDs.isEmpty && selectedCornerIDs.isEmpty {
            // A 3D face selection may enter the UV canvas without corner IDs.
            let records = mesh.corners
            for face in mesh.faces where selectedFaceIDs.contains(face.id) {
                let start = Int(face.cornerStart)
                for i in start..<(start + Int(face.cornerCount)) { selectedCornerIDs.insert(records[i].id) }
            }
        }
        selectedVertexIDs.removeAll()
        selectedEdgeIDs.removeAll()
        let remove = picked.faces.isEmpty ? picked.corners.isSubset(of: selectedCornerIDs)
                                          : picked.faces.isSubset(of: selectedFaceIDs)
        if remove {
            selectedFaceIDs.subtract(picked.faces)
            selectedCornerIDs.subtract(picked.corners)
        } else {
            selectedFaceIDs.formUnion(picked.faces)
            selectedCornerIDs.formUnion(picked.corners)
        }
        activeElementID = remove ? selectedFaceIDs.min() : picked.active
    }
}
