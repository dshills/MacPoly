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
    var colorLayers: [MeshLayerInfo] { layerList(color: true) }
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
        guard let id = layerID ?? renderColorLayerID, colorLayers.contains(where: { $0.id == id }) else { return nil }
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
        try editLayer(PG_LAYER_ADD, color: true, name: name, colors: colors)
    }

    func replacingColorLayer(_ id: UInt32, colors: [SIMD4<Float>]) throws -> MeshHandle {
        try editLayer(PG_LAYER_REPLACE, id: id, color: true, colors: colors)
    }

    func activatingColorLayer(_ id: UInt32) throws -> MeshHandle {
        try editLayer(PG_LAYER_EDIT, id: id, color: true)
    }

    func settingRenderColorLayer(_ id: UInt32) throws -> MeshHandle {
        try editLayer(PG_LAYER_RENDER, id: id, color: true)
    }

    func renamingLayer(_ id: UInt32, color: Bool = false, name: String) throws -> MeshHandle {
        try editLayer(PG_LAYER_RENAME, id: id, color: color, name: name)
    }

    func movingLayer(_ id: UInt32, color: Bool = false, to index: Int) throws -> MeshHandle {
        try editLayer(PG_LAYER_MOVE, id: id, color: color, destination: index)
    }

    func removingLayer(_ id: UInt32, color: Bool = false) throws -> MeshHandle {
        try editLayer(PG_LAYER_DELETE, id: id, color: color)
    }

    private func editLayer(_ action: PGLayerAction, id: UInt32 = 0, color: Bool = false,
                           destination: Int = 0, name: String = "", uv: [SIMD2<Float>]? = nil,
                           colors: [SIMD4<Float>]? = nil) throws -> MeshHandle {
        if action == PG_LAYER_ADD || action == PG_LAYER_RENAME {
            let layers = color ? colorLayers : uvLayers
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
