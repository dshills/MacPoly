import Foundation
import os
import simd
import PolyCore

/// Validate the original surface, before selecting a rendering backend. Repeated
/// placements reference the same evaluated triangles and never enter this loop.
public enum SurfacePreflight {
    /// Marks what the live view or an export can only show roughly. The scene itself is fine.
    public static let limitCode = "MATERIAL_APPROXIMATION"

    /// Warnings that are about the artist's scene. Reports still list the limits, but nobody has to act on them.
    public static func sceneWarnings(_ items: [DiagnosticItem]) -> [DiagnosticItem] {
        items.filter { $0.severity == .warning && $0.code != limitCode }
    }

    public static func tileNumber(_ uv: SIMD2<Float>) -> Int? {
        guard uv.x >= 0, uv.x < 10, uv.y >= 0, uv.y < 100 else { return nil }
        return 1001 + Int(uv.x) + 10 * Int(uv.y)
    }

    public static func diagnostics(
        mesh: EvaluatedRenderMesh, material: MaterialResource, slot: UInt32,
        images: [ImageID: ImageResource]
    ) -> [DiagnosticItem] {
        var diagnostics = [DiagnosticItem]()
        func note(_ code: String, _ detail: String, severity: DiagnosticSeverity = .warning) {
            diagnostics.append(.init(code: code, severity: severity, message: "\(material.name): \(detail)",
                                      targetEntity: material.id.uuidString))
        }
        var reportedHair = false
        var mat = material
        if mat.shaderGraph?.formatVersion == 2 {
            do {
                let ir = try MaterialIR.compile(material: mat)
                mat = ir.resolvedMaterial(from: mat)
                reportedHair = ir.approximations.contains(MaterialIR.hairLimit)
                for message in ir.approximations { note(limitCode, message) }
            } catch {
                note("MATERIAL_INVALID_GRAPH", error.localizedDescription, severity: .error)
                return diagnostics
            }
        }
        if case .blend = mat.alphaMode {
            note(limitCode, "The live view can draw see-through surfaces in the wrong order where they overlap, and their shadows are simpler. Realistic pictures show them right.")
        }
        if mat.hairRoughness > 0 && !reportedHair {
            note(limitCode, MaterialIR.hairLimit)
        }
        if mat.volumeDensity > 0 {
            note(limitCode, "Fog in this material is shaded like a plain surface, so light does not travel through it.")
        }
        let bindings = [mat.baseColorTexture, mat.normalTexture, mat.metallicRoughnessTexture,
                        mat.emissiveTexture, mat.occlusionTexture]
        var coverage = [UInt32: Set<Int>]()
        for binding in Set(bindings.compactMap { $0 }).sorted(by: { $0.imageID < $1.imageID }) {
            guard binding.uvLayerID != nil || binding.udimTiles != nil else { continue }
            let id = binding.uvLayerID ?? mesh.meshHandle.renderUVLayerID
            guard mesh.meshHandle.uvLayers.contains(where: { $0.id == id }) else {
                note("MATERIAL_UV_MISSING", "UV layer \(id) does not exist on the evaluated mesh.")
                continue
            }
            guard var tiles = binding.udimTiles else { continue }
            tiles[1001] = binding.imageID
            if tiles.keys.contains(where: { !(1001...2000).contains($0) }) {
                note("MATERIAL_TILE_RANGE", "UDIM indices must be in 1001...2000.", severity: .error)
                continue
            }
            if coverage[id] == nil, let values = mesh.meshHandle.uvCoordinates(layerID: id) {
                coverage[id] = touched(values, mesh: mesh, slot: slot)
            }
            let cells = coverage[id] ?? []
            if cells.contains(0) {
                note("MATERIAL_UDIM_OUTSIDE", "UVs extend outside the supported ten columns and 100 rows.")
            }
            let missing = cells.filter { number in
                guard number != 0 else { return false }
                guard let image = tiles[number].flatMap({ images[$0] }) else { return true }
                return image.isMissingOrCorrupt || image.encodedBytes.isEmpty
            }.sorted()
            if !missing.isEmpty {
                let list = missing.prefix(12).map(String.init).joined(separator: ", ")
                let more = missing.count > 12 ? " and \(missing.count - 12) more" : ""
                note("MATERIAL_UDIM_MISSING", "Missing tile \(list)\(more) on UV layer \(id).")
            }
        }
        return diagnostics.sorted { ($0.code, $0.message) < ($1.code, $1.message) }
    }

    /// Positive-area triangle/box overlap by separating axes. An edge lying
    /// exactly on an integer tile boundary does not require its neighbor.
    private static func touched(_ uv: [SIMD2<Float>], mesh: EvaluatedRenderMesh, slot: UInt32) -> Set<Int> {
        let display = mesh.displayMesh
        let indices = display.indices
        var used = Set<Int>()
        for submesh in display.submeshes where submesh.materialSlot == slot {
            let start = Int(submesh.indexOffset), end = start + Int(submesh.indexCount)
            for i in stride(from: start, to: end, by: 3) {
                let a = uv[Int(indices[i])], b = uv[Int(indices[i+1])], c = uv[Int(indices[i+2])]
                let lo = simd_min(a, simd_min(b, c)), hi = simd_max(a, simd_max(b, c))
                if lo.x < 0 || lo.y < 0 || hi.x > 10 || hi.y > 100 || lo.x >= 10 || lo.y >= 100 { used.insert(0) }
                guard hi.x >= 0, hi.y >= 0, lo.x < 10, lo.y < 100 else { continue }
                let x0 = Int(max(lo.x, 0)), y0 = Int(max(lo.y, 0))
                let x1 = max(x0 + 1, Int(ceil(min(hi.x, 10))))
                let y1 = max(y0 + 1, Int(ceil(min(hi.y, 100))))
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let cell = 1001 + x + 10 * y
                        if used.contains(cell) { continue }
                        let center = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                        func separates(_ edge: SIMD2<Float>) -> Bool {
                            let axis = SIMD2(-edge.y, edge.x)
                            let radius = 0.5 * (abs(axis.x) + abs(axis.y))
                            guard radius > 0 else { return false }
                            let da = simd_dot(a-center, axis), db = simd_dot(b-center, axis), dc = simd_dot(c-center, axis)
                            return max(da, db, dc) <= -radius || min(da, db, dc) >= radius
                        }
                        if lo.x == hi.x || lo.y == hi.y || (!separates(b-a) && !separates(c-b) && !separates(a-c)) {
                            used.insert(cell)
                        }
                    }
                }
            }
        }
        return used
    }
}

final class SurfaceDiagnosticCache: Sendable {
    private struct Key: Hashable {
        let hash: String
        let material: MaterialResource
        let slot: UInt32
        let unavailable: Set<ImageID>
    }
    private let entries = OSAllocatedUnfairLock(initialState: [Key: [DiagnosticItem]]())

    func clear() { entries.withLock { $0.removeAll() } }

    func diagnostics(meshes: [String: EvaluatedRenderMesh], instances: [RenderInstance],
                     batches: [RenderInstanceBatch], snapshot: DocumentSnapshot, reference: Bool) -> [DiagnosticItem] {
        guard snapshot.materials.values.contains(where: Self.needsCheck) else { return [] }
        var seen = Set<Key>()
        var result = [DiagnosticItem]()
        func check(_ host: RenderInstance) {
            guard let mesh = meshes[host.contentKey] else { return }
            for (slot, identifier) in host.materialSlots.enumerated() {
                guard let id = identifier, let mat = snapshot.materials[id], Self.needsCheck(mat) else { continue }
                var unavailable = Set<ImageID>()
                for case let binding? in Self.bindings(mat) where binding.udimTiles != nil {
                    var ids = binding.udimTiles!.values.map { $0 }
                    ids.append(binding.imageID)
                    for imageID in ids {
                        if let image = snapshot.images[imageID], !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty { continue }
                        unavailable.insert(imageID)
                    }
                }
                let key = Key(hash: mesh.renderCacheKey, material: mat, slot: UInt32(slot), unavailable: unavailable)
                guard seen.insert(key).inserted else { continue }
                if !reference, let hit = entries.withLock({ $0[key] }) {
                    result.append(contentsOf: hit)
                    continue
                }
                let notes = SurfacePreflight.diagnostics(mesh: mesh, material: mat, slot: UInt32(slot), images: snapshot.images)
                if !reference {
                    entries.withLock { cache in
                        if cache.count >= 128 { cache.removeAll() }
                        cache[key] = notes
                    }
                }
                result.append(contentsOf: notes)
            }
        }
        for instance in instances { check(instance) }
        for batch in batches { check(batch.prototype) }
        return result
    }

    private static func bindings(_ mat: MaterialResource) -> [TextureBinding?] {
        [mat.baseColorTexture, mat.normalTexture, mat.metallicRoughnessTexture, mat.emissiveTexture, mat.occlusionTexture]
    }

    private static func needsCheck(_ mat: MaterialResource) -> Bool {
        mat.shaderGraph?.formatVersion == 2 || mat.alphaMode == .blend || mat.hairRoughness > 0 ||
            mat.volumeDensity > 0 || bindings(mat).contains { $0?.uvLayerID != nil || $0?.udimTiles != nil }
    }
}
