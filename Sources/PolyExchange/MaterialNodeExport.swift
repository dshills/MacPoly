import Foundation
import PolyCore
import PolyEvaluation

/// Exchange files carry the images of visual material nodes, never the nodes or the pictures inside them.
extension MaterialResource {
    /// What other apps can show. Typed programs have their own projection and stay as they are.
    var withoutVisualNodes: MaterialResource {
        guard let graph = shaderGraph, graph.program == nil else { return withoutCover }
        var copy = withoutCover
        copy.shaderGraph = nil
        return copy
    }

    /// Other apps would read the wear that lies over a real-size material as glow and soft shadows.
    var withoutCover: MaterialResource {
        guard realSize?.covered == true else { return self }
        var copy = self
        copy.emissiveTexture = nil
        copy.occlusionTexture = nil
        copy.realSize?.covered = false
        return copy
    }
}

extension DocumentSnapshot {
    /// - Parameter averaging: The file has no place for a metal and roughness image, so live materials use its average instead.
    func withoutVisualNodes(averaging: Bool = false) -> DocumentSnapshot {
        var copy = self
        for (id, material) in materials {
            guard let graph = material.shaderGraph, graph.program == nil else {
                if material.realSize?.covered == true { copy.materials[id] = material.withoutCover }
                continue
            }
            var plain = material.withoutVisualNodes
            if averaging, graph.maps != nil, let binding = plain.metallicRoughnessTexture, let image = images[binding.imageID],
               !image.isMissingOrCorrupt, let pixels = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false),
               let mean = Self.mean(pixels.bytes) {
                plain.roughnessFactor = min(1, max(0, plain.roughnessFactor * mean.x))
                plain.metallicFactor = min(1, max(0, plain.metallicFactor * mean.y))
                plain.metallicRoughnessTexture = nil
            }
            copy.materials[id] = plain
        }
        return copy
    }

    /// Average of the green and blue channels, 0 to 1.
    private static func mean(_ bytes: [UInt8]) -> SIMD2<Double>? {
        guard bytes.count >= 4 else { return nil }
        var green = 0, blue = 0
        for i in stride(from: 0, to: bytes.count - 3, by: 4) {
            green += Int(bytes[i + 1])
            blue += Int(bytes[i + 2])
        }
        return SIMD2(Double(green), Double(blue)) / (255 * Double(bytes.count / 4))
    }

    /// Names the materials whose nodes stay behind. `carried` says what the file does get.
    func visualNodeNotes(_ ids: some Sequence<MaterialID>, carried: String = "The images made from them transfer.") -> [String] {
        let sized = Set(ids).compactMap { materials[$0] }.filter { $0.realSize != nil }
        func sizedNames(_ covered: Bool) -> String { sized.filter { !covered || $0.realSize?.covered == true }.map(\.name).sorted().joined(separator: ", ") }
        let sizes = (sized.isEmpty ? [] : ["Real size stays in MacPoly. Other apps lay these materials out by the UV map, so their pattern can change size and repeat. Materials: \(sizedNames(false))."])
            + (sizedNames(true).isEmpty ? [] : ["Wear, dust and wetness on real-size materials stay in MacPoly. Materials: \(sizedNames(true))."])
        let graphs = Set(ids).compactMap { id in materials[id].flatMap { item in item.shaderGraph.map { (item.name, $0) } } }.filter { $0.1.program == nil }
        func names(_ live: Bool) -> String {
            graphs.filter { ($0.1.maps != nil) == live }.map(\.0).sorted().joined(separator: ", ")
        }
        let live = names(true), still = names(false)
        return sizes + (live.isEmpty ? [] : ["Material nodes stay in MacPoly. \(carried) Materials: \(live)."])
            + (still.isEmpty ? [] : ["Material nodes stay in MacPoly. Only the images and values already on the material transfer. Materials: \(still)."])
    }

    func materialIDs(on objects: some Sequence<ObjectID>) -> Set<MaterialID> {
        Set(objects.flatMap { self.objects[$0]?.kind.meshData?.materialSlots.compactMap { $0 } ?? [] })
    }

    /// For files that hold one UV map for each mesh. When every image on a mesh uses the same other map, that one is written.
    func usingOnlyBoundMap() -> DocumentSnapshot {
        var layers = [MeshID: Set<UInt32?>]()
        for object in objects.values {
            guard let data = object.kind.meshData else { continue }
            for case let id? in data.materialSlots {
                layers[data.meshID, default: []].formUnion(materials[id]?.withoutBakedLight.allTextureBindings.map(\.uvLayerID) ?? [])
            }
        }
        var snapshot = self
        for (id, used) in layers where used.count == 1 {
            guard case let layer?? = used.first, let mesh = meshes[id], mesh.renderUVLayerID != layer,
                  let changed = try? mesh.settingRenderUVLayer(layer) else { continue }
            snapshot.meshes[id] = changed
        }
        return snapshot
    }
}
