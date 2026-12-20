import Foundation

private struct AtlasKey: Hashable {
    let tiles: [ImageID]
    let isSRGB: Bool
}

public extension DocumentSnapshot {
    /// Export-only copy. The native material, tile images and UV coordinates
    /// remain available in the original snapshot for subsequent edits.
    func atlasingUDIM2x2(resourceBroker: ResourceBroker = .shared) throws -> DocumentSnapshot {
        var output = self
        var cache: [AtlasKey: ImageID] = [:]
        var generatedBytes = 0
        let numbers = [1001, 1002, 1011, 1012]
        func atlas(_ source: TextureBinding, isSRGB: Bool) throws -> ImageID {
            var ids = source.udimTiles ?? [:]
            if let first = ids[1001], first != source.imageID {
                throw PolyCoreError.invalidOperation("UDIM tile 1001 must match the binding's base image.")
            }
            ids[1001] = source.imageID
            guard Set(ids.keys) == Set(numbers) else {
                throw PolyCoreError.invalidOperation("A 2 × 2 atlas requires exactly tiles 1001, 1002, 1011 and 1012.")
            }
            let key = AtlasKey(tiles: numbers.compactMap { ids[$0] }, isSRGB: isSRGB)
            if let id = cache[key] { return id }
            guard let first = images[source.imageID], (1...2048).contains(first.width), (1...2048).contains(first.height) else {
                throw PolyCoreError.invalidOperation("Atlas tiles must be available and at most 2048 pixels per side.")
            }
            let w = first.width, h = first.height
            let bytes = 16 * w * h
            guard generatedBytes <= (512 << 20) - bytes else {
                throw PolyCoreError.invalidOperation("Atlas output exceeds the 512 MiB decoded image limit.")
            }
            let lease = try resourceBroker.acquire(.init(cpuScratchBytes: bytes * 3), documentID: documentID)
            defer { lease.release() }
            var pixels = Data(count: bytes)
            for (index, id) in key.tiles.enumerated() {
                try Task.checkCancellation()
                guard let tile = images[id], !tile.isMissingOrCorrupt, tile.width == w, tile.height == h,
                      let decoded = ColorService.decodeRGBA8(data: tile.encodedBytes, isSRGB: isSRGB),
                      decoded.width == w, decoded.height == h else {
                    throw PolyCoreError.invalidOperation("All four UDIM tiles must decode at matching dimensions.")
                }
                // Top-left UV origin. 1011/1012 occupy the second row.
                pixels.withUnsafeMutableBytes { dst in
                    decoded.bytes.withUnsafeBytes { src in
                        for y in 0..<h {
                            let start = ((index / 2 * h + y) * 2 + index % 2) * 4 * w
                            dst.baseAddress!.advanced(by: start).copyMemory(
                                from: src.baseAddress!.advanced(by: y * 4 * w), byteCount: w * 4)
                        }
                    }
                }
            }
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: 2*w, height: 2*h, isSRGB: isSRGB).get()
            let image = ImageResource(name: first.name + " Atlas", format: .png, width: 2*w, height: 2*h, encodedBytes: png)
            output.images[image.id] = image
            cache[key] = image.id
            generatedBytes += bytes
            return image.id
        }

        // Map dependencies are per mesh. Keep an independent map for the
        // atlas whenever another texture still needs the original coordinates.
        var used: [MeshID: Set<MaterialID>] = [:]
        for object in objects.values {
            guard let data = object.kind.meshData else { continue }
            used[data.meshID, default: []].formUnion(data.materialSlots.compactMap { $0 })
        }
        var resolved: [MaterialID: MaterialResource] = [:]
        for meshID in used.keys.sorted() {
            guard let source = meshes[meshID], let ids = used[meshID] else { continue }
            let bindings = ids.compactMap { materials[$0] }.flatMap(\.allTextureBindings)
            let tiled = Set(bindings.filter { $0.udimTiles != nil }.map { $0.uvLayerID ?? source.renderUVLayerID })
            guard !tiled.isEmpty else { continue }
            let plain = Set(bindings.filter { $0.udimTiles == nil }.map { $0.uvLayerID ?? source.renderUVLayerID })
            var mesh = source
            var destinations: [UInt32: UInt32] = [:]
            for layer in tiled.sorted() {
                guard let uv = source.uvCoordinates(layerID: layer),
                      uv.allSatisfy({ (0...2).contains($0.x) && (0...2).contains($0.y) }) else {
                    throw PolyCoreError.invalidOperation("Atlas UVs must lie inside the two-by-two tile region.")
                }
                let scaled = uv.map { $0 * 0.5 }
                if plain.contains(layer) {
                    var name = "Atlas \(layer)"
                    while mesh.uvLayers.contains(where: { $0.name == name }) { name += "+" }
                    mesh = try mesh.addingUVLayer(name: name, coordinates: scaled)
                    destinations[layer] = mesh.uvLayers.last?.id
                } else {
                    mesh = try mesh.replacingUVLayer(layer, coordinates: scaled)
                    destinations[layer] = layer
                }
            }
            output.meshes[meshID] = mesh

            for id in ids.sorted() {
                guard var mat = materials[id], mat.allTextureBindings.contains(where: { $0.udimTiles != nil }) else { continue }
                if mat.shaderGraph?.program?.textures.contains(where: { $0.udimTiles != nil }) == true {
                    throw PolyCoreError.invalidOperation("Bake the material's tiled graph inputs to texture slots before atlas export.")
                }
                let slots: [WritableKeyPath<MaterialResource, TextureBinding?>] = [
                    \.baseColorTexture, \.metallicRoughnessTexture, \.normalTexture, \.occlusionTexture, \.emissiveTexture
                ]
                for slot in slots {
                    guard var binding = mat[keyPath: slot], binding.udimTiles != nil else { continue }
                    let layer = binding.uvLayerID ?? source.renderUVLayerID
                    binding.imageID = try atlas(binding, isSRGB: slot == \.baseColorTexture || slot == \.emissiveTexture)
                    binding.udimTiles = nil
                    if destinations[layer] != layer { binding.uvLayerID = destinations[layer] }
                    binding.wrapS = .clampToEdge
                    binding.wrapT = .clampToEdge
                    mat[keyPath: slot] = binding
                }
                if let existing = resolved[id], existing != mat {
                    throw PolyCoreError.invalidOperation("Shared materials need the same UV layout. Make this material unique before atlasing.")
                }
                resolved[id] = mat
                output.materials[id] = mat
            }
        }
        return output
    }
}
